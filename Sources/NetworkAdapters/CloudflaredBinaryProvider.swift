import CryptoKit
import Foundation
import Synchronization

#if os(macOS)
    import Darwin
    import Security

    public struct CloudflaredBinaryArtifact: Equatable, Sendable {
        public let version: String
        public let archiveURL: URL
        public let archiveSHA256Hex: String
        public let binarySHA256Hex: String

        public init(version: String, archiveURL: URL, archiveSHA256Hex: String, binarySHA256Hex: String) {
            self.version = version
            self.archiveURL = archiveURL
            self.archiveSHA256Hex = archiveSHA256Hex.lowercased()
            self.binarySHA256Hex = binarySHA256Hex.lowercased()
        }

        public static func pinnedDefault() -> Self {
            #if arch(arm64)
                let name = "cloudflared-darwin-arm64.tgz"
                let digest = "f6d58eeec91ad1ec5fd1f7e4a587303772929b2625be5d24068033851c36ff55"
                let binaryDigest = "8654fbdc9057f3e13e95f7892f417f8643113bee1b91ee2388fd0acb05210d55"
            #else
                let name = "cloudflared-darwin-amd64.tgz"
                let digest = "6153d9ec629174882a3adbff2f7dc5a24b4f3bdd7ccc38eaa84fba26eb890311"
                let binaryDigest = "870dc2094f98befdd993c455234562be4eee51f8fca6e2e356df4579fa7e6766"
            #endif
            let url = URL(
                string: "https://github.com/cloudflare/cloudflared/releases/download/2026.11.2/\(name)"
            ) ?? URL(fileURLWithPath: "/usr/local/bin/cloudflared")
            return Self(version: "2026.11.2", archiveURL: url, archiveSHA256Hex: digest, binarySHA256Hex: binaryDigest)
        }
    }

    public protocol CloudflaredArchiveDownloader: Sendable {
        func downloadArchive(from url: URL) async throws(NetworkAdapterError) -> Data
    }

    public struct URLSessionCloudflaredArchiveDownloader: CloudflaredArchiveDownloader {
        public static let maxArchiveBytes = 64 * 1024 * 1024

        var loader = BoundedHTTPSLoader(
            redirects: .followHTTPS,
            maxBytes: Self.maxArchiveBytes,
            idleSeconds: 30,
            totalSeconds: 3600
        )

        public init() {}

        public func downloadArchive(from url: URL) async throws(NetworkAdapterError) -> Data {
            guard url.scheme?.lowercased() == "https" else {
                throw .cloudflaredUnavailable("cloudflared download URL must use HTTPS")
            }
            let data: Data
            let response: HTTPURLResponse
            do {
                (data, response) = try await loader.data(for: URLRequest(url: url))
            } catch BoundedHTTPSLoader.LoadError.tooLarge {
                throw .cloudflaredUnavailable("cloudflared archive size is out of bounds")
            } catch {
                throw .cloudflaredUnavailable("failed to download cloudflared: \(error.localizedDescription)")
            }
            guard response.statusCode == 200 else {
                throw .cloudflaredUnavailable("cloudflared download returned a non-200 status")
            }
            guard !data.isEmpty else {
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
            if let bundledURL {
                try checkDirectory(bundledURL.deletingLastPathComponent(), source: .bundle)
                try await verifyBinary(bundledURL, source: .bundle)
                return bundledURL
            }
            let directory = try prepareCache()
            let binary = directory.appendingPathComponent("cloudflared")
            var info = stat()
            if lstat(binary.path, &info) == 0 {
                try await verifyBinary(binary, source: .cache)
                return binary
            }
            guard errno == ENOENT else { throw Self.unsafePath }
            let archiveData = try await downloader.downloadArchive(from: artifact.archiveURL)
            let actualDigest = Self.sha256Hex(archiveData)
            guard actualDigest == artifact.archiveSHA256Hex else {
                throw .cloudflaredUnavailable(
                    "cloudflared checksum mismatch: expected \(artifact.archiveSHA256Hex), got \(actualDigest)"
                )
            }
            try await extractVerifiedArchive(archiveData, into: prepareCache(), binaryDestination: binary)
            try await verifyBinary(binary, source: .cache)
            return binary
        }

        public static func sha256Hex(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        private enum Source {
            case bundle, cache
        }

        private static let unsafePath = NetworkAdapterError.cloudflaredUnavailable("unsafe cloudflared path")

        private func prepareCache() throws(NetworkAdapterError) -> URL {
            guard artifact.version.isEmpty == false, artifact.version != ".", artifact.version != "..",
                  artifact.version.contains("/") == false else { throw Self.unsafePath }
            let directory = cacheDirectory.appendingPathComponent(artifact.version, isDirectory: true)
            try checkDirectory(cacheDirectory, source: .cache)
            try checkDirectory(directory, source: .cache)
            return directory
        }

        private func openPath(_ url: URL, flags: Int32) -> Int32 {
            let path = url.path
            let systemAlias = path.hasPrefix("/var/") || path.hasPrefix("/tmp/")
            return open(systemAlias ? "/private" + path : path, flags | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
        }

        private func checkDirectory(_ url: URL, source: Source) throws(NetworkAdapterError) {
            var descriptor = openPath(url, flags: O_RDONLY | O_DIRECTORY)
            if descriptor < 0, errno == ENOENT, source == .cache {
                do {
                    try FileManager.default.createDirectory(
                        at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
                    )
                } catch {
                    throw Self.unsafePath
                }
                descriptor = openPath(url, flags: O_RDONLY | O_DIRECTORY)
            }
            guard descriptor >= 0 else { throw Self.unsafePath }
            defer { close(descriptor) }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_uid == geteuid() else { throw Self.unsafePath }
            try enforcePrivateMode(descriptor, info: info, source: source)
        }

        private func enforcePrivateMode(_ descriptor: Int32, info: stat, source: Source) throws(NetworkAdapterError) {
            guard info.st_mode & 0o7777 != 0o700 else { return }
            guard source == .cache, fchmod(descriptor, 0o700) == 0 else { throw Self.unsafePath }
        }

        private func verifyBinary(_ url: URL, source: Source) async throws(NetworkAdapterError) {
            let descriptor = openPath(url, flags: O_RDONLY)
            guard descriptor >= 0 else { throw Self.unsafePath }
            defer { close(descriptor) }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_uid == geteuid(), info.st_nlink == 1 else { throw Self.unsafePath }
            guard try executableDigest(descriptor) == artifact.binarySHA256Hex else {
                throw .cloudflaredUnavailable("cloudflared binary checksum mismatch")
            }
            try await verifySignature(url)
            try enforcePrivateMode(descriptor, info: info, source: source)
            var current = stat()
            guard lstat(url.path, &current) == 0, current.st_dev == info.st_dev, current.st_ino == info.st_ino,
                  current.st_mode & 0o7777 == 0o700 else { throw Self.unsafePath }
        }

        private func executableDigest(_ descriptor: Int32) throws(NetworkAdapterError) -> String {
            let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)
            var digest = SHA256()
            do {
                while let bytes = try file.read(upToCount: 1024 * 1024) {
                    digest.update(data: bytes)
                }
            } catch {
                throw .cloudflaredUnavailable("failed to read cloudflared binary")
            }
            return digest.finalize().map { String(format: "%02x", $0) }.joined()
        }

        private func verifySignature(_ url: URL) async throws(NetworkAdapterError) {
            let isValid = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                DispatchQueue.global(qos: .utility).async {
                    var code: SecStaticCode?
                    var requirement: SecRequirement?
                    let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures)
                    guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
                          SecRequirementCreateWithString("anchor apple generic" as CFString, [], &requirement)
                          == errSecSuccess,
                          let requirement,
                          SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
                    else {
                        continuation.resume(returning: false)
                        return
                    }
                    continuation.resume(returning: true)
                }
            }
            guard isValid else {
                throw .cloudflaredUnavailable("invalid cloudflared signature")
            }
        }

        private func extractVerifiedArchive(
            _ archiveData: Data,
            into destinationDir: URL,
            binaryDestination: URL
        ) async throws(NetworkAdapterError) {
            let fm = FileManager.default
            let stagingDir = destinationDir.appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
            guard mkdir(stagingDir.path, 0o700) == 0 else { throw Self.unsafePath }
            defer { try? fm.removeItem(at: stagingDir) }
            let archiveFile = stagingDir.appendingPathComponent("cloudflared.tgz")
            do {
                try archiveData.write(to: archiveFile, options: .atomic)
            } catch {
                throw .cloudflaredUnavailable("failed to install cloudflared: \(error.localizedDescription)")
            }
            let tar = Process()
            tar.executableURL = URL(filePath: "/usr/bin/tar")
            tar.arguments = ["-xzf", archiveFile.path, "-C", stagingDir.path, "cloudflared"]
            let exitStatus = try await runProcess(tar)
            guard exitStatus == 0 else {
                throw .cloudflaredUnavailable("failed to extract cloudflared archive")
            }
            let extracted = stagingDir.appendingPathComponent("cloudflared")
            try await verifyBinary(extracted, source: .cache)
            guard renamex_np(extracted.path, binaryDestination.path, UInt32(RENAME_EXCL)) == 0 || errno == EEXIST else {
                throw .cloudflaredUnavailable("failed to publish cloudflared")
            }
        }

        private func runProcess(_ process: Process) async throws(NetworkAdapterError) -> Int32 {
            do {
                return try await runProcessAndWaitForExit(process)
            } catch {
                throw .cloudflaredUnavailable("failed to install cloudflared: \(error.localizedDescription)")
            }
        }
    }

    func runProcessAndWaitForExit(_ process: Process) async throws -> Int32 {
        let finished = Mutex(false)
        return try await withCheckedThrowingContinuation { continuation in
            process.terminationHandler = { exited in
                let shouldResume = finished.withLock { done -> Bool in
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldResume {
                    continuation.resume(returning: exited.terminationStatus)
                }
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                let shouldResume = finished.withLock { done -> Bool in
                    guard !done else { return false }
                    done = true
                    return true
                }
                if shouldResume {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
#endif
