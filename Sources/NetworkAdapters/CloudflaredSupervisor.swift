import CryptoKit
import Foundation
import Synchronization
import TransportCore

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

    public struct CloudflaredProcessLaunch: Equatable, Sendable {
        public let executableURL: URL
        public let arguments: [String]
        public let environment: [String: String]
    }

    public protocol CloudflaredProcessHandle: AnyObject, Sendable {
        var stderrLines: AsyncStream<String> { get }
        func terminate() async
        func waitUntilExit() async -> Int32
    }

    public protocol CloudflaredProcessRunning: Sendable {
        func launch(_ request: CloudflaredProcessLaunch) throws(NetworkAdapterError) -> any CloudflaredProcessHandle
    }

    public final class SystemCloudflaredProcessHandle: CloudflaredProcessHandle {
        public let stderrLines: AsyncStream<String>
        private let process: Process
        private let stderrPipe: Pipe
        private let terminatedState = Mutex<Bool>(false)

        init(process: Process, stderrPipe: Pipe) {
            self.process = process
            self.stderrPipe = stderrPipe
            let (stream, continuation) = AsyncStream<String>.makeStream()
            stderrLines = stream
            let buffer = Mutex<String>("")
            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    let remainder = buffer.withLock { current -> String in
                        let value = current
                        current = ""
                        return value
                    }
                    if !remainder.isEmpty {
                        continuation.yield(remainder)
                    }
                    continuation.finish()
                    return
                }
                guard let chunk = String(data: data, encoding: .utf8) else {
                    return
                }
                let readyLines = buffer.withLock { current -> [String] in
                    current.append(chunk)
                    var lines: [String] = []
                    while let newline = current.firstIndex(of: "\n") {
                        lines.append(String(current[..<newline]))
                        current.removeSubrange(...newline)
                    }
                    return lines
                }
                for line in readyLines {
                    continuation.yield(line)
                }
            }
        }

        public func terminate() async {
            let shouldTerminate = terminatedState.withLock { done -> Bool in
                if done {
                    return false
                }
                done = true
                return true
            }
            guard shouldTerminate else {
                return
            }
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            if process.isRunning {
                process.terminate()
            }
        }

        public func waitUntilExit() async -> Int32 {
            await withCheckedContinuation { continuation in
                if !process.isRunning {
                    continuation.resume(returning: process.terminationStatus)
                    return
                }
                process.terminationHandler = { finished in
                    continuation.resume(returning: finished.terminationStatus)
                }
            }
        }
    }

    public struct SystemCloudflaredProcessRunner: CloudflaredProcessRunning {
        public init() {}

        public func launch(
            _ request: CloudflaredProcessLaunch
        ) throws(NetworkAdapterError) -> any CloudflaredProcessHandle {
            let process = Process()
            let stderrPipe = Pipe()
            process.executableURL = request.executableURL
            process.arguments = request.arguments
            process.environment = ProcessInfo.processInfo.environment.merging(request.environment) { _, new in new }
            process.standardOutput = FileHandle.nullDevice
            process.standardError = stderrPipe
            do {
                try process.run()
            } catch {
                throw .cloudflaredUnavailable("failed to start cloudflared: \(error.localizedDescription)")
            }
            return SystemCloudflaredProcessHandle(process: process, stderrPipe: stderrPipe)
        }
    }

    public enum CloudflaredTunnelState: Equatable, Sendable {
        case stopped
        case runningNamed(route: TransportRoute)
        case runningQuick(route: TransportRoute, startedAtUnixSeconds: Int64, expiresAtUnixSeconds: Int64)
        case failed(String)
    }

    public actor CloudflaredSupervisor {
        public typealias Clock = @Sendable () -> Int64
        public typealias ExpiryHandler = @Sendable () async -> Void

        private let binaryProvider: any CloudflaredBinaryProviding
        private let processRunner: any CloudflaredProcessRunning
        private let clock: Clock
        private let quickTunnelStartupTimeoutSeconds: TimeInterval

        private var activeHandle: (any CloudflaredProcessHandle)?
        private var monitorTask: Task<Void, Never>?
        private var expiryTask: Task<Void, Never>?
        private var onQuickTunnelExpired: ExpiryHandler?
        public private(set) var state: CloudflaredTunnelState = .stopped

        public init(
            binaryProvider: any CloudflaredBinaryProviding = DefaultCloudflaredBinaryProvider(),
            processRunner: any CloudflaredProcessRunning = SystemCloudflaredProcessRunner(),
            clock: @escaping Clock = { Int64(Date().timeIntervalSince1970) },
            quickTunnelStartupTimeoutSeconds: TimeInterval = 15.0
        ) {
            self.binaryProvider = binaryProvider
            self.processRunner = processRunner
            self.clock = clock
            self.quickTunnelStartupTimeoutSeconds = max(0.5, quickTunnelStartupTimeoutSeconds)
        }

        public func setQuickTunnelExpiryHandler(_ handler: ExpiryHandler?) {
            onQuickTunnelExpired = handler
        }

        public var activeRoute: TransportRoute? {
            switch state {
            case let .runningNamed(route), let .runningQuick(route, _, _):
                route
            case .stopped, .failed:
                nil
            }
        }

        public func startNamedTunnel(
            hostname: String,
            tunnelToken: String
        ) async throws(NetworkAdapterError) -> TransportRoute {
            let trimmedToken = tunnelToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedToken.isEmpty else {
                throw .cloudflaredUnavailable("Cloudflare Named Tunnel token is empty")
            }
            let route: TransportRoute
            do {
                route = try TransportRoute.parse("cf://\(hostname.trimmingCharacters(in: .whitespacesAndNewlines))")
            } catch {
                throw .cloudflaredUnavailable("invalid Cloudflare Named Tunnel hostname")
            }
            await stop()
            let binaryURL = try await binaryProvider.resolveBinaryURL()
            let launch = CloudflaredProcessLaunch(
                executableURL: binaryURL,
                arguments: ["tunnel", "--no-autoupdate", "run"],
                environment: ["TUNNEL_TOKEN": trimmedToken]
            )
            let handle = try processRunner.launch(launch)
            activeHandle = handle
            state = .runningNamed(route: route)
            monitorTask = Task {
                let code = await handle.waitUntilExit()
                self.handleProcessExit(handle: handle, status: code)
            }
            return route
        }

        public func startQuickTunnel(
            localPort: UInt16,
            policyGuard: QuickTunnelGuard
        ) async throws(NetworkAdapterError) -> TransportRoute {
            let startedAt = clock()
            do throws(AccessPolicyError) {
                try policyGuard.validateActive(startedAtUnixSeconds: startedAt, nowUnixSeconds: startedAt)
            } catch .quickTunnelDisabled {
                throw .quickTunnelDisabled
            } catch {
                throw .quickTunnelExpired
            }
            guard localPort > 0 else {
                throw .cloudflaredUnavailable("loopback Dual-WSS listener port must be bound before Quick Tunnel")
            }
            await stop()
            let binaryURL = try await binaryProvider.resolveBinaryURL()
            let launch = CloudflaredProcessLaunch(
                executableURL: binaryURL,
                arguments: [
                    "tunnel",
                    "--no-autoupdate",
                    "--protocol",
                    "http2",
                    "--url",
                    "http://127.0.0.1:\(localPort)"
                ],
                environment: [:]
            )
            let handle = try processRunner.launch(launch)
            let route: TransportRoute
            do throws(NetworkAdapterError) {
                route = try await awaitQuickTunnelRoute(from: handle)
            } catch {
                await handle.terminate()
                state = .failed("Quick Tunnel failed to publish a trycloudflare.com URL")
                throw error
            }
            let expiresAt = startedAt + policyGuard.maxIdleSeconds
            activeHandle = handle
            state = .runningQuick(route: route, startedAtUnixSeconds: startedAt, expiresAtUnixSeconds: expiresAt)
            monitorTask = Task {
                let code = await handle.waitUntilExit()
                self.handleProcessExit(handle: handle, status: code)
            }
            scheduleQuickTunnelExpiry(afterSeconds: policyGuard.maxIdleSeconds)
            return route
        }

        public func stop() async {
            expiryTask?.cancel()
            expiryTask = nil
            monitorTask?.cancel()
            monitorTask = nil
            let handle = activeHandle
            activeHandle = nil
            state = .stopped
            await handle?.terminate()
        }

        public static func parseQuickTunnelRoute(fromLogLine line: String) -> TransportRoute? {
            guard let httpsRange = line.range(of: "https://") else {
                return nil
            }
            let afterScheme = line[httpsRange.upperBound...]
            let hostSlice = afterScheme.prefix { char in
                char.isASCII && (char.isLetter || char.isNumber || char == "-" || char == ".")
            }
            let candidate = String(hostSlice).lowercased()
            guard candidate.hasSuffix(".trycloudflare.com") else {
                return nil
            }
            return try? TransportRoute.parse("cfq://\(candidate)")
        }

        private func awaitQuickTunnelRoute(
            from handle: any CloudflaredProcessHandle
        ) async throws(NetworkAdapterError) -> TransportRoute {
            let timeout = quickTunnelStartupTimeoutSeconds
            return try await runWithTimeout(seconds: timeout) {
                for await line in handle.stderrLines {
                    if let route = Self.parseQuickTunnelRoute(fromLogLine: line) {
                        return route
                    }
                }
                throw NetworkAdapterError.cloudflaredUnavailable(
                    "cloudflared exited before publishing a Quick Tunnel URL"
                )
            }
        }

        private func scheduleQuickTunnelExpiry(afterSeconds seconds: Int64) {
            expiryTask?.cancel()
            expiryTask = Task {
                do {
                    try await Task.sleep(for: .seconds(seconds))
                } catch {
                    return
                }
                await self.expireQuickTunnelIfRunning()
            }
        }

        private func expireQuickTunnelIfRunning() async {
            guard case .runningQuick = state else {
                return
            }
            await stop()
            if let onQuickTunnelExpired {
                await onQuickTunnelExpired()
            }
        }

        private func handleProcessExit(handle: any CloudflaredProcessHandle, status: Int32) {
            guard activeHandle === handle else {
                return
            }
            activeHandle = nil
            expiryTask?.cancel()
            expiryTask = nil
            state = .failed("cloudflared exited with status \(status)")
        }
    }
#endif
