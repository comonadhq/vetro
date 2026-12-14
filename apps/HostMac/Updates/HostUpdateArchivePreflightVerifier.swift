import CoreProtocol
import CryptoKit
import Foundation
import Synchronization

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

struct HostUpdateVerifiedArchive: Equatable, Sendable {
    let archiveSHA256: Data
    let archiveFileURL: URL?
    let stagingDirectoryURL: URL?

    init(
        archiveSHA256: Data,
        archiveFileURL: URL? = nil,
        stagingDirectoryURL: URL? = nil
    ) {
        self.archiveSHA256 = archiveSHA256
        self.archiveFileURL = archiveFileURL
        self.stagingDirectoryURL = stagingDirectoryURL
    }

    func cleanupStagingDirectory() {
        if let stagingDirectoryURL {
            try? FileManager.default.removeItem(at: stagingDirectoryURL)
        }
    }
}

enum HostUpdatePreflightOutcome: Equatable, Sendable {
    case verified(HostUpdateVerifiedArchive)
    case signatureInvalid
    case networkError
    case installFailed

    static func verified(archiveSHA256: Data) -> Self {
        .verified(HostUpdateVerifiedArchive(archiveSHA256: archiveSHA256))
    }
}

protocol HostUpdateArchivePreflightVerifying: Sendable {
    func downloadAndVerify(
        _ request: HostUpdatePreflightRequest,
        onProgress: @escaping @Sendable (_ stage: HostUpdatePreflightStage, _ percent: UInt8) -> Void
    ) async -> HostUpdatePreflightOutcome
}

struct SystemHostUpdateArchivePreflightVerifier: HostUpdateArchivePreflightVerifying {
    typealias ArchiveDownloader = @Sendable (
        _ fileURL: URL,
        _ destinationURL: URL,
        _ onProgress: @escaping @Sendable (UInt8) -> Void
    ) async -> Bool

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
        var keepTempRoot = false
        defer {
            if !keepTempRoot {
                try? fileManager.removeItem(at: tempRoot)
            }
        }

        let archiveName = sanitizedArchiveFileName(from: request.fileURL)
        let archiveURL = tempRoot.appendingPathComponent(archiveName, isDirectory: false)
        onProgress(.downloading, 0)
        let downloaded = await archiveDownloader(request.fileURL, archiveURL) { percent in
            onProgress(.downloading, min(percent, 99))
        }
        guard downloaded else {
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
        let extractOutcome = await verifyExtractedBundle(
            archiveURL: archiveURL,
            tempRoot: tempRoot,
            request: request,
            onProgress: onProgress
        )
        if let failure = extractOutcome {
            return failure
        }
        keepTempRoot = true
        return .verified(HostUpdateVerifiedArchive(
            archiveSHA256: archiveSHA256,
            archiveFileURL: archiveURL,
            stagingDirectoryURL: tempRoot
        ))
    }

    private func verifyExtractedBundle(
        archiveURL: URL,
        tempRoot: URL,
        request: HostUpdatePreflightRequest,
        onProgress: @escaping @Sendable (_ stage: HostUpdatePreflightStage, _ percent: UInt8) -> Void
    ) async -> HostUpdatePreflightOutcome? {
        let fileManager = FileManager.default
        let extractDir = tempRoot.appendingPathComponent("extracted", isDirectory: true)
        do {
            try fileManager.createDirectory(at: extractDir, withIntermediateDirectories: true)
        } catch {
            return .installFailed
        }
        defer { try? fileManager.removeItem(at: extractDir) }
        onProgress(.extracting, 0)
        guard await extractArchive(archiveURL, to: extractDir), !Task.isCancelled else {
            return .installFailed
        }
        onProgress(.extracting, 50)
        guard let appBundleURL = SystemHostUpdateSignatureVerifier.resolveUniqueSparkleAppBundle(
            in: extractDir,
            hostBundleURL: request.hostBundleURL,
            bundleIdentifier: request.hostBundleIdentifier,
            expectedVersion: request.expectedVersion
        ), codeSignatureChecker(appBundleURL, request.hostBundleURL, request.hostBundleIdentifier) else {
            return .signatureInvalid
        }
        onProgress(.extracting, 100)
        return nil
    }

    static func defaultDownloadArchive(
        fileURL: URL,
        destinationURL: URL,
        onProgress: @escaping @Sendable (UInt8) -> Void
    ) async -> Bool {
        guard fileURL.scheme?.lowercased() == "https" else {
            return false
        }
        let config = URLSessionConfiguration.ephemeral
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 300
        let delegate = HTTPSStreamingDownloadDelegate(
            destinationURL: destinationURL,
            maxArchiveBytes: maxArchiveBytes,
            onProgress: onProgress
        )
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let task = session.downloadTask(with: fileURL)
                guard delegate.attach(task: task, continuation: continuation) else {
                    task.cancel()
                    continuation.resume(returning: false)
                    return
                }
                task.resume()
            }
        } onCancel: {
            delegate.cancel()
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
}

private final class HTTPSStreamingDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct State {
        var task: URLSessionDownloadTask?
        var continuation: CheckedContinuation<Bool, Never>?
        var cancelled = false
        var didMoveFile = false
        var lastReportedPercent: UInt8 = 0
    }

    private let destinationURL: URL
    private let maxArchiveBytes: Int64
    private let onProgress: @Sendable (UInt8) -> Void
    private let state = Mutex(State())

    init(
        destinationURL: URL,
        maxArchiveBytes: Int64,
        onProgress: @escaping @Sendable (UInt8) -> Void
    ) {
        self.destinationURL = destinationURL
        self.maxArchiveBytes = maxArchiveBytes
        self.onProgress = onProgress
    }

    func attach(task: URLSessionDownloadTask, continuation: CheckedContinuation<Bool, Never>) -> Bool {
        state.withLock { current in
            guard !current.cancelled else {
                return false
            }
            current.task = task
            current.continuation = continuation
            return true
        }
    }

    func cancel() {
        let taskToCancel = state.withLock { current -> URLSessionDownloadTask? in
            current.cancelled = true
            return current.task
        }
        taskToCancel?.cancel()
    }

    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(request.url?.scheme?.lowercased() == "https" ? request : nil)
    }

    func urlSession(
        _: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData _: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        if totalBytesWritten > maxArchiveBytes {
            downloadTask.cancel()
            return
        }
        guard totalBytesExpectedToWrite > 0 else {
            return
        }
        let rawPercent = min(99, max(0, (totalBytesWritten * 100) / totalBytesExpectedToWrite))
        let percent = UInt8(rawPercent)
        let shouldReport = state.withLock { current -> Bool in
            guard !current.cancelled, percent > current.lastReportedPercent else {
                return false
            }
            current.lastReportedPercent = percent
            return true
        }
        if shouldReport {
            onProgress(percent)
        }
    }

    func urlSession(
        _: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let http = downloadTask.response as? HTTPURLResponse,
              (200 ... 299).contains(http.statusCode),
              http.url?.scheme?.lowercased() == "https",
              let values = try? location.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              size > 0,
              Int64(size) <= maxArchiveBytes
        else {
            return
        }
        do {
            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.moveItem(at: location, to: destinationURL)
            state.withLock { $0.didMoveFile = true }
        } catch {
            state.withLock { $0.didMoveFile = false }
        }
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (continuation, succeeded) = state.withLock { current -> (CheckedContinuation<Bool, Never>?, Bool) in
            let next = current.continuation
            current.continuation = nil
            current.task = nil
            return (next, error == nil && !current.cancelled && current.didMoveFile)
        }
        continuation?.resume(returning: succeeded)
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
