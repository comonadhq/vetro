import CryptoKit
import Foundation

#if os(macOS)
    public struct CloudflaredBinaryArtifact: Equatable, Sendable {
        public let version: String
        public let archiveURL: URL
        public let archiveSHA256Hex: String

        public init(version: String, archiveURL: URL, archiveSHA256Hex: String) {
            self.version = version
            self.archiveURL = archiveURL
            self.archiveSHA256Hex = archiveSHA256Hex.lowercased()
        }

        public static func pinnedDefault() -> Self {
            #if arch(arm64)
                let name = "cloudflared-darwin-arm64.tgz"
                let digest = "f6d58eeec91ad1ec5fd1f7e4a587303772929b2625be5d24068033851c36ff55"
            #else
                let name = "cloudflared-darwin-amd64.tgz"
                let digest = "6153d9ec629174882a3adbff2f7dc5a24b4f3bdd7ccc38eaa84fba26eb890311"
            #endif
            let url = URL(
                string: "https://github.com/cloudflare/cloudflared/releases/download/2026.11.2/\(name)"
            ) ?? URL(fileURLWithPath: "/usr/local/bin/cloudflared")
            return Self(version: "2026.11.2", archiveURL: url, archiveSHA256Hex: digest)
        }
    }

    public protocol CloudflaredArchiveDownloader: Sendable {
        func downloadArchive(from url: URL) async throws(NetworkAdapterError) -> Data
    }

    public struct URLSessionCloudflaredArchiveDownloader: CloudflaredArchiveDownloader {
        public static let maxArchiveBytes = 64 * 1024 * 1024

        public init() {}

        public func downloadArchive(from url: URL) async throws(NetworkAdapterError) -> Data {
            guard url.scheme?.lowercased() == "https" else {
                throw .cloudflaredUnavailable("cloudflared download URL must use HTTPS")
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 30
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await URLSession.shared.data(for: request)
            } catch {
                throw .cloudflaredUnavailable("failed to download cloudflared: \(error.localizedDescription)")
            }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw .cloudflaredUnavailable("cloudflared download returned a non-200 status")
            }
            guard !data.isEmpty, data.count <= Self.maxArchiveBytes else {
                throw .cloudflaredUnavailable("cloudflared archive size is out of bounds")
            }
            return data
        }
    }

    public protocol CloudflaredBinaryProviding: Sendable {
        func resolveBinaryURL() async throws(NetworkAdapterError) -> URL
    }

    public struct DefaultCloudflaredBinaryProvider: CloudflaredBinaryProviding {
        public let artifact: CloudflaredBinaryArtifact
        public let bundledURL: URL?
        public let cacheDirectory: URL
        private let downloader: any CloudflaredArchiveDownloader

        public init(
            artifact: CloudflaredBinaryArtifact = .pinnedDefault(),
            bundledURL: URL? = Bundle.main.url(forAuxiliaryExecutable: "cloudflared"),
            cacheDirectory: URL = DefaultCloudflaredBinaryProvider.defaultCacheDirectory(),
            downloader: any CloudflaredArchiveDownloader = URLSessionCloudflaredArchiveDownloader()
        ) {
            self.artifact = artifact
            self.bundledURL = bundledURL
            self.cacheDirectory = cacheDirectory
            self.downloader = downloader
        }

        public static func defaultCacheDirectory() -> URL {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            return base.appendingPathComponent("VetroHost/bin", isDirectory: true)
        }

        public func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
            let fm = FileManager.default
            if let bundledURL, fm.isExecutableFile(atPath: bundledURL.path) {
                return bundledURL
            }
            let versionedDir = cacheDirectory.appendingPathComponent(artifact.version, isDirectory: true)
            let cachedBinary = versionedDir.appendingPathComponent("cloudflared")
            let digestMarker = versionedDir.appendingPathComponent("archive.sha256")
            if fm.isExecutableFile(atPath: cachedBinary.path),
               let recorded = try? String(contentsOf: digestMarker, encoding: .utf8)
                   .trimmingCharacters(in: .whitespacesAndNewlines),
               recorded.lowercased() == artifact.archiveSHA256Hex {
                return cachedBinary
            }
            let archiveData = try await downloader.downloadArchive(from: artifact.archiveURL)
            let actualDigest = Self.sha256Hex(archiveData)
            guard actualDigest == artifact.archiveSHA256Hex else {
                throw .cloudflaredUnavailable(
                    "cloudflared checksum mismatch: expected \(artifact.archiveSHA256Hex), got \(actualDigest)"
                )
            }
            try extractVerifiedArchive(
                archiveData,
                into: versionedDir,
                binaryDestination: cachedBinary,
                digestMarker: digestMarker
            )
            return cachedBinary
        }

        public static func sha256Hex(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        private func extractVerifiedArchive(
            _ archiveData: Data,
            into destinationDir: URL,
            binaryDestination: URL,
            digestMarker: URL
        ) throws(NetworkAdapterError) {
            let fm = FileManager.default
            let stagingDir = destinationDir.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: stagingDir) }
            do {
                try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
                let archiveFile = stagingDir.appendingPathComponent("cloudflared.tgz")
                try archiveData.write(to: archiveFile, options: .atomic)
                let tar = Process()
                tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                tar.arguments = ["-xzf", archiveFile.path, "-C", stagingDir.path]
                try tar.run()
                tar.waitUntilExit()
                guard tar.terminationStatus == 0 else {
                    throw NetworkAdapterError.cloudflaredUnavailable("failed to extract cloudflared archive")
                }
                let extracted = stagingDir.appendingPathComponent("cloudflared")
                guard fm.fileExists(atPath: extracted.path) else {
                    throw NetworkAdapterError.cloudflaredUnavailable("cloudflared binary missing from archive")
                }
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: extracted.path)
                try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
                if fm.fileExists(atPath: binaryDestination.path) {
                    try fm.removeItem(at: binaryDestination)
                }
                try fm.moveItem(at: extracted, to: binaryDestination)
                try artifact.archiveSHA256Hex.write(to: digestMarker, atomically: true, encoding: .utf8)
            } catch let error as NetworkAdapterError {
                throw error
            } catch {
                throw .cloudflaredUnavailable("failed to install cloudflared: \(error.localizedDescription)")
            }
        }
    }
#endif
