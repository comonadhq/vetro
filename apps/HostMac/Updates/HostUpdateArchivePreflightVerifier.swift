import CoreProtocol
import CryptoKit
import Foundation

enum HostUpdatePreflightStage: Equatable, Sendable {
    case downloading
    case extracting
}

struct HostUpdatePreflightRequest: Equatable, Sendable {
    let expectedVersion: HostUpdateVersionInfo
    let fileURL: URL
    let expectedEdPublicKeyBase64: String
    let expectedEdSignatureBase64: String
    let hostBundleURL: URL
    let hostBundleIdentifier: String
}

enum HostUpdatePreflightOutcome: Equatable, Sendable {
    case verified(archiveSHA256: Data)
    case signatureInvalid
    case networkError
    case installFailed
}

protocol HostUpdateArchivePreflightVerifying: Sendable {
    func downloadAndVerify(
        _ request: HostUpdatePreflightRequest,
        onProgress: @escaping @Sendable (_ stage: HostUpdatePreflightStage, _ percent: UInt8) -> Void
    ) async -> HostUpdatePreflightOutcome
}

struct SystemHostUpdateArchivePreflightVerifier: HostUpdateArchivePreflightVerifying {
    typealias ArchiveDownloader = @Sendable (_ fileURL: URL, _ destinationURL: URL) async -> Bool

    private static let maxArchiveBytes: Int64 = 512 * 1024 * 1024

    private let archiveDownloader: ArchiveDownloader
    private let codeSignatureChecker: SystemHostUpdateSignatureVerifier.CodeSignatureChecker

    init(
        archiveDownloader: @escaping ArchiveDownloader = SystemHostUpdateArchivePreflightVerifier
            .defaultDownloadArchive,
        codeSignatureChecker: @escaping SystemHostUpdateSignatureVerifier.CodeSignatureChecker =
            SystemHostUpdateSignatureVerifier.defaultVerifyDeveloperIDCodeSignature
    ) {
        self.archiveDownloader = archiveDownloader
        self.codeSignatureChecker = codeSignatureChecker
    }

    func downloadAndVerify(
        _ request: HostUpdatePreflightRequest,
        onProgress: @escaping @Sendable (_ stage: HostUpdatePreflightStage, _ percent: UInt8) -> Void
    ) async -> HostUpdatePreflightOutcome {
        guard request.fileURL.scheme?.lowercased() == "https" else {
            return .signatureInvalid
        }
        let fileManager = FileManager.default
        let tempRoot = fileManager.temporaryDirectory
            .appendingPathComponent("vetro-update-preflight-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        } catch {
            return .installFailed
        }
        defer { try? fileManager.removeItem(at: tempRoot) }

        let archiveName = sanitizedArchiveFileName(from: request.fileURL)
        let archiveURL = tempRoot.appendingPathComponent(archiveName, isDirectory: false)
        onProgress(.downloading, 0)
        guard await archiveDownloader(request.fileURL, archiveURL) else {
            return Task.isCancelled ? .installFailed : .networkError
        }
        guard !Task.isCancelled else {
            return .installFailed
        }
        onProgress(.downloading, 100)

        guard let archiveSHA256 = verifyEd25519AndDigest(
            archiveURL: archiveURL,
            publicKeyBase64: request.expectedEdPublicKeyBase64,
            signatureBase64: request.expectedEdSignatureBase64
        ) else {
            return .signatureInvalid
        }

        let extractDir = tempRoot.appendingPathComponent("extracted", isDirectory: true)
        do {
            try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: true)
        } catch {
            return .installFailed
        }
        onProgress(.extracting, 0)
        guard await extractArchive(archiveURL, to: extractDir), !Task.isCancelled else {
            return .installFailed
        }
        onProgress(.extracting, 100)

        guard let appBundleURL = findSingleMatchingAppBundle(
            in: extractDir,
            bundleIdentifier: request.hostBundleIdentifier,
            expectedVersion: request.expectedVersion
        ), codeSignatureChecker(appBundleURL, request.hostBundleURL, request.hostBundleIdentifier) else {
            return .signatureInvalid
        }
        return .verified(archiveSHA256: archiveSHA256)
    }

    static func defaultDownloadArchive(fileURL: URL, destinationURL: URL) async -> Bool {
        guard fileURL.scheme?.lowercased() == "https" else {
            return false
        }
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        let delegate = HTTPSOnlyRedirectDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (tempFileURL, response) = try await session.download(from: fileURL)
            guard let http = response as? HTTPURLResponse,
                  (200 ... 299).contains(http.statusCode),
                  http.url?.scheme?.lowercased() == "https"
            else {
                try? FileManager.default.removeItem(at: tempFileURL)
                return false
            }
            let values = try tempFileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true,
                  let size = values.fileSize,
                  size > 0,
                  Int64(size) <= maxArchiveBytes
            else {
                try? FileManager.default.removeItem(at: tempFileURL)
                return false
            }
            try FileManager.default.moveItem(at: tempFileURL, to: destinationURL)
            return true
        } catch {
            return false
        }
    }

    private func verifyEd25519AndDigest(
        archiveURL: URL,
        publicKeyBase64: String,
        signatureBase64: String
    ) -> Data? {
        guard SystemHostUpdateSignatureVerifier.verifyEd25519Archive(
                  archiveURL: archiveURL,
                  publicKeyBase64: publicKeyBase64,
                  signatureBase64: signatureBase64
              ), let data = try? Data(contentsOf: archiveURL, options: .mappedIfSafe),
              !data.isEmpty
        else {
            return nil
        }
        return Data(SHA256.hash(data: data))
    }

    private func sanitizedArchiveFileName(from url: URL) -> String {
        let candidate = url.lastPathComponent.lowercased()
        if candidate.hasSuffix(".tar.xz") { return "update.tar.xz" }
        if candidate.hasSuffix(".tar.gz") { return "update.tar.gz" }
        if candidate.hasSuffix(".tar.bz2") { return "update.tar.bz2" }
        if candidate.hasSuffix(".tgz") { return "update.tgz" }
        if candidate.hasSuffix(".tbz") { return "update.tbz" }
        if candidate.hasSuffix(".txz") { return "update.txz" }
        return "update.zip"
    }

    private func extractArchive(_ archiveURL: URL, to destinationURL: URL) async -> Bool {
        let name = archiveURL.lastPathComponent.lowercased()
        let executableURL: URL
        let arguments: [String]
        if name.hasSuffix(".zip") {
            executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            arguments = ["-x", "-k", archiveURL.path, destinationURL.path]
        } else {
            executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            arguments = ["-xf", archiveURL.path, "-C", destinationURL.path]
        }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = executableURL
                process.arguments = arguments
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                    process.waitUntilExit()
                    continuation.resume(returning: process.terminationStatus == 0)
                } catch {
                    continuation.resume(returning: false)
                }
            }
        }
    }

    private func findSingleMatchingAppBundle(
        in directory: URL,
        bundleIdentifier: String,
        expectedVersion: HostUpdateVersionInfo
    ) -> URL? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let matched = children.filter { child in
            guard child.pathExtension.lowercased() == "app",
                  let values = try? child.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true,
                  values.isSymbolicLink != true
            else {
                return false
            }
            return SystemHostUpdateSignatureVerifier.bundleMatchesExpected(
                child,
                bundleIdentifier: bundleIdentifier,
                expectedVersion: expectedVersion
            )
        }
        return matched.count == 1 ? matched.first : nil
    }
}

private final class HTTPSOnlyRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        request.url?.scheme?.lowercased() == "https" ? request : nil
    }
}

extension SystemHostUpdateSignatureVerifier {
    func existingPersistentDownloadTokenNames(bundleIdentifier: String) -> Set<String> {
        guard let root = persistentDownloadsRootOverride ?? Self.sparkleCacheSubdirectoryURL(
            bundleIdentifier: bundleIdentifier,
            subdirectory: "PersistentDownloads"
        ), let entries = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        return Set(entries.map(\.lastPathComponent))
    }

    func verifyAndPurgeUnverifiedPersistentDownloads(_ input: HostUpdateDownloadedArchiveCheckInput) -> Bool {
        guard let root = persistentDownloadsRootOverride ?? Self.sparkleCacheSubdirectoryURL(
            bundleIdentifier: input.bundleIdentifier,
            subdirectory: "PersistentDownloads"
        ) else {
            return false
        }
        let candidates = Self.candidatePersistentDownloadEntries(
            in: root,
            preDownloadTokenNames: input.preDownloadTokenNames,
            minimumModifiedAt: input.minimumModifiedAt
        )
        if input.forcePurge {
            Self.purgeEntries(candidates)
            return false
        }
        guard candidates.count == 1,
              let tokenDir = candidates.first,
              let archiveFile = Self.singleSparkleArchiveInTokenDirectory(tokenDir)
        else {
            Self.purgeEntries(candidates)
            return false
        }
        let matchesDigest = (try? Data(contentsOf: archiveFile, options: .mappedIfSafe))
            .map { Data(SHA256.hash(data: $0)) == input.expectedArchiveSHA256 } ?? false
        let matchesEd = Self.verifyEd25519Archive(
            archiveURL: archiveFile,
            publicKeyBase64: input.expectedEdPublicKeyBase64,
            signatureBase64: input.expectedEdSignatureBase64
        )
        guard matchesDigest, matchesEd else {
            Self.purgeEntries(candidates)
            return false
        }
        return true
    }

    private static func purgeEntries(_ entries: [URL]) {
        for entry in entries {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    private static func candidatePersistentDownloadEntries(
        in root: URL,
        preDownloadTokenNames: Set<String>?,
        minimumModifiedAt: Date
    ) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }
        if let excluded = preDownloadTokenNames {
            return entries.filter { !excluded.contains($0.lastPathComponent) }
        }
        let cutoff = minimumModifiedAt.addingTimeInterval(-2)
        return entries.filter { entry in
            guard let values = try? entry.resourceValues(forKeys: Set(keys)),
                  let modifiedAt = values.contentModificationDate
            else {
                return false
            }
            return modifiedAt >= cutoff
        }
    }

    private static func singleSparkleArchiveInTokenDirectory(_ tokenDir: URL) -> URL? {
        let fileManager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard let tokenValues = try? tokenDir.resourceValues(forKeys: Set(keys)),
              tokenValues.isDirectory == true,
              tokenValues.isSymbolicLink != true,
              let nameDirs = try? fileManager.contentsOfDirectory(
                  at: tokenDir,
                  includingPropertiesForKeys: keys,
                  options: [.skipsHiddenFiles]
              ),
              nameDirs.count == 1,
              let nameDir = nameDirs.first,
              let nameValues = try? nameDir.resourceValues(forKeys: Set(keys)),
              nameValues.isDirectory == true,
              nameValues.isSymbolicLink != true,
              let archives = try? fileManager.contentsOfDirectory(
                  at: nameDir,
                  includingPropertiesForKeys: keys,
                  options: [.skipsHiddenFiles]
              ),
              archives.count == 1,
              let archiveFile = archives.first,
              let archiveValues = try? archiveFile.resourceValues(forKeys: Set(keys)),
              archiveValues.isRegularFile == true,
              archiveValues.isSymbolicLink != true
        else {
            return nil
        }
        return archiveFile
    }
}
