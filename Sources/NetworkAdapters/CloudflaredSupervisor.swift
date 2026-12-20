import Foundation
import Synchronization
import TransportCore

#if os(macOS)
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
        static let maxBufferedStderrLines = 256
        static let maxBufferedPartialLineBytes = 16384

        public let stderrLines: AsyncStream<String>
        private let stderrContinuation: AsyncStream<String>.Continuation
        private let process: Process
        private let stderrPipe: Pipe
        private let terminatedState = Mutex<Bool>(false)

        init(process: Process, stderrPipe: Pipe) {
            self.process = process
            self.stderrPipe = stderrPipe
            let (stream, continuation) = AsyncStream<String>.makeStream(
                bufferingPolicy: .bufferingNewest(Self.maxBufferedStderrLines)
            )
            stderrLines = stream
            stderrContinuation = continuation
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
                    if current.utf8.count > Self.maxBufferedPartialLineBytes {
                        current = String(current.suffix(Self.maxBufferedPartialLineBytes))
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
            stderrContinuation.finish()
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
        public typealias ActivityChecker = @Sendable () async -> Bool
        public typealias ExpiryHandler = @Sendable (UInt64?) async -> Void
        public typealias UnexpectedExitHandler = @Sendable (UInt64?, Int32) async -> Void

        private let binaryProvider: any CloudflaredBinaryProviding
        let processRunner: any CloudflaredProcessRunning
        private let clock: Clock
        let quickTunnelStartupTimeoutSeconds: TimeInterval
        private let quickTunnelPollIntervalSeconds: TimeInterval

        var activeHandle: (any CloudflaredProcessHandle)?
        var activeHandleGeneration: UInt64?
        var activeConfigDirectory: URL?
        var monitorTask: Task<Void, Never>?
        struct TerminationWaiterObserver {
            let id: UUID
            let minCount: Int
            let continuation: CheckedContinuation<Bool, Never>
        }

        var pendingTerminations: [UUID: Task<Void, Never>] = [:]
        var completedTerminationCount = 0
        var activeTerminationWaiters = 0
        var terminationWaiterObservers: [TerminationWaiterObserver] = []
        var completedTerminationObservers: [TerminationWaiterObserver] = []
        private var expiryTask: Task<Void, Never>?
        private var quickTunnelActivityChecker: ActivityChecker?
        private var onQuickTunnelExpired: ExpiryHandler?
        private var onUnexpectedExit: UnexpectedExitHandler?
        private var generation: UInt64 = 0
        var publishedRouteGeneration: UInt64?
        private var minimumAllowedEpoch: UInt64 = 0
        private var lastQuickTunnelActivityUnixSeconds: Int64 = 0
        public private(set) var state: CloudflaredTunnelState = .stopped

        public init(
            binaryProvider: any CloudflaredBinaryProviding = DefaultCloudflaredBinaryProvider(),
            processRunner: any CloudflaredProcessRunning = SystemCloudflaredProcessRunner(),
            clock: @escaping Clock = { Int64(Date().timeIntervalSince1970) },
            quickTunnelStartupTimeoutSeconds: TimeInterval = 15.0,
            quickTunnelPollIntervalSeconds: TimeInterval = 1.0
        ) {
            self.binaryProvider = binaryProvider
            self.processRunner = processRunner
            self.clock = clock
            self.quickTunnelStartupTimeoutSeconds = max(0.5, quickTunnelStartupTimeoutSeconds)
            self.quickTunnelPollIntervalSeconds = max(0.01, quickTunnelPollIntervalSeconds)
        }

        public func setQuickTunnelActivityChecker(_ checker: ActivityChecker?) {
            quickTunnelActivityChecker = checker
        }

        public func setQuickTunnelExpiryHandler(_ handler: ExpiryHandler?) {
            onQuickTunnelExpired = handler
        }

        public func setUnexpectedExitHandler(_ handler: UnexpectedExitHandler?) {
            onUnexpectedExit = handler
        }

        public func recordQuickTunnelActivity() {
            guard case let .runningQuick(route, startedAt, expiresAt) = state else {
                return
            }
            let now = clock()
            let idleBudget = max(60, expiresAt - lastQuickTunnelActivityUnixSeconds)
            lastQuickTunnelActivityUnixSeconds = max(lastQuickTunnelActivityUnixSeconds, now)
            state = .runningQuick(
                route: route,
                startedAtUnixSeconds: startedAt,
                expiresAtUnixSeconds: lastQuickTunnelActivityUnixSeconds + idleBudget
            )
        }

        public var activeRoute: TransportRoute? {
            switch state {
            case let .runningNamed(route), let .runningQuick(route, _, _):
                route
            case .stopped, .failed:
                nil
            }
        }

        public var quickTunnelExpiresAtUnixSeconds: Int64? {
            if case let .runningQuick(_, _, expiresAt) = state {
                return expiresAt
            }
            return nil
        }

        public func startQuickTunnel(
            localPort: UInt16,
            policyGuard: QuickTunnelGuard,
            startedAtUnixSeconds: Int64? = nil,
            startEpoch: UInt64? = nil
        ) async throws(NetworkAdapterError) -> TransportRoute {
            let startedAt = startedAtUnixSeconds ?? clock()
            do throws(AccessPolicyError) {
                try policyGuard.validateActive(startedAtUnixSeconds: startedAt, nowUnixSeconds: clock())
            } catch .quickTunnelDisabled {
                throw .quickTunnelDisabled
            } catch {
                throw .quickTunnelExpired
            }
            guard localPort > 0 else {
                throw .cloudflaredUnavailable("loopback Dual-WSS listener port must be bound before Quick Tunnel")
            }
            let (startGeneration, binaryURL) = try await prepareLaunchBinary(startEpoch: startEpoch)
            let launch = CloudflaredProcessLaunch(
                executableURL: binaryURL,
                arguments: [
                    "tunnel", "--no-autoupdate", "--protocol", "http2", "--url", "http://127.0.0.1:\(localPort)"
                ],
                environment: [:]
            )
            let handle = try processRunner.launch(launch)
            activeHandle = handle
            activeHandleGeneration = startGeneration
            let route = try await awaitQuickTunnelRouteOrFail(handle: handle, startGeneration: startGeneration)
            guard !Task.isCancelled,
                  isEpochAllowed(startEpoch),
                  generation == startGeneration,
                  activeHandle === handle
            else {
                let ownsHandle = activeHandle === handle
                if ownsHandle {
                    activeHandle = nil
                    activeHandleGeneration = nil
                }
                await handle.terminate()
                if ownsHandle, generation == startGeneration, pendingTerminations.isEmpty {
                    publishedRouteGeneration = nil
                    state = .stopped
                }
                throw .connectionClosed
            }
            let readyAt = max(startedAt, clock())
            lastQuickTunnelActivityUnixSeconds = readyAt
            let expiresAt = readyAt + policyGuard.maxIdleSeconds
            publishedRouteGeneration = startGeneration
            state = .runningQuick(route: route, startedAtUnixSeconds: readyAt, expiresAtUnixSeconds: expiresAt)
            monitorTask = Task {
                let code = await handle.waitUntilExit()
                await self.handleProcessExit(
                    handle: handle,
                    expectedGeneration: startGeneration,
                    startEpoch: startEpoch,
                    status: code
                )
            }
            scheduleQuickTunnelIdleWatch(
                generation: startGeneration,
                startEpoch: startEpoch,
                policyGuard: policyGuard
            )
            return route
        }

        private func awaitQuickTunnelRouteOrFail(
            handle: any CloudflaredProcessHandle,
            startGeneration: UInt64
        ) async throws(NetworkAdapterError) -> TransportRoute {
            do throws(NetworkAdapterError) {
                return try await awaitQuickTunnelRoute(from: handle)
            } catch {
                let ownsHandle = activeHandle === handle
                if ownsHandle {
                    activeHandle = nil
                    activeHandleGeneration = nil
                }
                await handle.terminate()
                if ownsHandle, generation == startGeneration, pendingTerminations.isEmpty {
                    publishedRouteGeneration = nil
                    state = .failed("Quick Tunnel failed to publish a trycloudflare.com URL")
                }
                throw error
            }
        }

        func prepareLaunchBinary(
            startEpoch: UInt64?
        ) async throws(NetworkAdapterError) -> (UInt64, URL) {
            guard !Task.isCancelled, isEpochAllowed(startEpoch) else {
                throw .connectionClosed
            }
            if let startEpoch {
                minimumAllowedEpoch = max(minimumAllowedEpoch, startEpoch)
            }
            let startGeneration = await stopAndAdvanceGeneration(awaitExistingTerminations: false)
            guard !Task.isCancelled, isEpochAllowed(startEpoch), generation == startGeneration else {
                throw .connectionClosed
            }
            let binaryURL = try await binaryProvider.resolveBinaryURL()
            guard !Task.isCancelled, isEpochAllowed(startEpoch), generation == startGeneration else {
                throw .connectionClosed
            }
            return (startGeneration, binaryURL)
        }

        public func stop(minimumEpoch: UInt64? = nil) async {
            _ = await stopAndAdvanceGeneration(minimumEpoch: minimumEpoch)
        }

        private func isEpochAllowed(_ startEpoch: UInt64?) -> Bool {
            startEpoch.map { $0 >= minimumAllowedEpoch } ?? true
        }

        private func stopAndAdvanceGeneration(
            minimumEpoch: UInt64? = nil,
            awaitExistingTerminations: Bool = true
        ) async -> UInt64 {
            if let minimumEpoch {
                guard minimumEpoch >= minimumAllowedEpoch else { return generation }
                minimumAllowedEpoch = minimumEpoch
            }
            generation &+= 1
            let currentGeneration = generation
            expiryTask?.cancel()
            expiryTask = nil
            monitorTask?.cancel()
            monitorTask = nil
            let handle = activeHandle
            let handleGeneration = activeHandleGeneration
            activeHandle = nil
            activeHandleGeneration = nil
            let configDir = activeConfigDirectory
            activeConfigDirectory = nil
            let ownedRouteGeneration = (handleGeneration != nil && handleGeneration == publishedRouteGeneration)
                ? handleGeneration
                : nil
            var tasksToAwait = awaitExistingTerminations ? Array(pendingTerminations.values) : []
            if handle != nil || configDir != nil {
                let termID = UUID()
                let termTask = Task {
                    await handle?.terminate()
                    if let configDir { try? FileManager.default.removeItem(at: configDir) }
                    self.pendingTerminations.removeValue(forKey: termID)
                    if let ownedRouteGeneration, self.publishedRouteGeneration == ownedRouteGeneration {
                        self.publishedRouteGeneration = nil
                        self.state = .stopped
                    }
                    self.recordTerminationCompleted()
                }
                pendingTerminations[termID] = termTask
                tasksToAwait.append(termTask)
            }
            if !tasksToAwait.isEmpty {
                recordTerminationWaiterJoined()
                defer { activeTerminationWaiters -= 1 }
                for task in tasksToAwait { await task.value }
            }
            if generation == currentGeneration, pendingTerminations.isEmpty, publishedRouteGeneration == nil {
                state = .stopped
            }
            return currentGeneration
        }

        private func removeActiveConfigDirectory() {
            guard let configDir = activeConfigDirectory else { return }
            activeConfigDirectory = nil
            try? FileManager.default.removeItem(at: configDir)
        }

        func setRunningNamedState(route: TransportRoute, generation startGeneration: UInt64) {
            publishedRouteGeneration = startGeneration
            state = .runningNamed(route: route)
        }
    }

    extension CloudflaredSupervisor {
        private func scheduleQuickTunnelIdleWatch(
            generation expectedGeneration: UInt64,
            startEpoch: UInt64?,
            policyGuard: QuickTunnelGuard
        ) {
            expiryTask?.cancel()
            let pollNanoseconds = UInt64(max(10, Int(quickTunnelPollIntervalSeconds * 1000))) * 1_000_000
            expiryTask = Task {
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(nanoseconds: pollNanoseconds)
                    } catch {
                        return
                    }
                    let shouldStop = await self.evaluateQuickTunnelIdleExpiry(
                        expectedGeneration: expectedGeneration,
                        startEpoch: startEpoch,
                        policyGuard: policyGuard
                    )
                    if shouldStop {
                        return
                    }
                }
            }
        }

        private func evaluateQuickTunnelIdleExpiry(
            expectedGeneration: UInt64,
            startEpoch: UInt64?,
            policyGuard: QuickTunnelGuard
        ) async -> Bool {
            guard generation == expectedGeneration, case .runningQuick = state else {
                return true
            }
            let isQuickSessionActive = await quickTunnelActivityChecker?() ?? false
            guard generation == expectedGeneration, case let .runningQuick(route, startedAt, _) = state else {
                return true
            }
            let now = clock()
            if isQuickSessionActive {
                lastQuickTunnelActivityUnixSeconds = max(lastQuickTunnelActivityUnixSeconds, now)
                state = .runningQuick(
                    route: route,
                    startedAtUnixSeconds: startedAt,
                    expiresAtUnixSeconds: lastQuickTunnelActivityUnixSeconds + policyGuard.maxIdleSeconds
                )
                return false
            }
            do throws(AccessPolicyError) {
                try policyGuard.validateActive(
                    startedAtUnixSeconds: lastQuickTunnelActivityUnixSeconds,
                    nowUnixSeconds: now
                )
                state = .runningQuick(
                    route: route,
                    startedAtUnixSeconds: startedAt,
                    expiresAtUnixSeconds: lastQuickTunnelActivityUnixSeconds + policyGuard.maxIdleSeconds
                )
                return false
            } catch {
                await stop()
                if let onQuickTunnelExpired {
                    await onQuickTunnelExpired(startEpoch)
                }
                return true
            }
        }

        func handleProcessExit(
            handle: any CloudflaredProcessHandle,
            expectedGeneration: UInt64,
            startEpoch: UInt64?,
            status: Int32
        ) async {
            guard generation == expectedGeneration, activeHandle === handle else {
                return
            }
            activeHandle = nil
            activeHandleGeneration = nil
            removeActiveConfigDirectory()
            expiryTask?.cancel()
            expiryTask = nil
            publishedRouteGeneration = nil
            state = .failed("cloudflared exited with status \(status)")
            if let onUnexpectedExit {
                await onUnexpectedExit(startEpoch, status)
            }
        }
    }
#endif
