import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import TransportCore
@testable import NetworkAdapters

#if os(macOS)
    func makeConnectedDualWSSLoopback() async throws
        -> (HostDualWebSocketServer, ClientDualWebSocketTransport) {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 1_800_000_000)
        ])
        let server = HostDualWebSocketServer(hostStaticKey: hostKey, peerStore: peerStore)
        let port = try await server.listen(port: 0)
        let client = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        _ = try await client.connect(
            endpoint: DualWebSocketEndpoint(loopbackPort: port),
            hostPublicKey: hostKey.publicKey
        )
        return (server, client)
    }

    final class QuickTunnelTestState: Sendable {
        struct Values {
            var now: Int64 = 1_800_000_000
            var active: Bool
            var expiredEpochs: [UInt64?] = []
            var observedExpiryCallback = false
            var routeAtExpiry: TransportRoute?
            var stateAtExpiry: CloudflaredTunnelState?
        }

        let values: Mutex<Values>
        init(active: Bool) { values = Mutex(Values(active: active)) }
    }

    struct QuickTunnelTestFixture: Sendable {
        let state: QuickTunnelTestState
        let clockStream: AsyncStream<Int64>
        let activityStream: AsyncStream<Bool>
        let expiryStream: AsyncStream<UInt64?>
        let finishStreams: @Sendable () -> Void
        let supervisor: CloudflaredSupervisor
        let handle: ControlledCloudflaredHandle
        let route: TransportRoute

        static func start(
            hostname: String,
            initialActive: Bool,
            terminateGate: LifecycleGate? = nil
        ) async throws -> QuickTunnelTestFixture {
            let state = QuickTunnelTestState(active: initialActive)
            let (clockStream, clockCont) = AsyncStream<Int64>.makeStream()
            let (activityStream, activityCont) = AsyncStream<Bool>.makeStream()
            let (expiryStream, expiryCont) = AsyncStream<UInt64?>.makeStream()
            let runner = ControlledCloudflaredRunner()
            let supervisor = CloudflaredSupervisor(
                binaryProvider: ImmediateBinaryProvider(),
                processRunner: runner,
                clock: {
                    let now = state.values.withLock { $0.now }
                    clockCont.yield(now)
                    return now
                },
                quickTunnelStartupTimeoutSeconds: 5.0,
                quickTunnelPollIntervalSeconds: 0.02
            )
            await supervisor.setQuickTunnelActivityChecker {
                let active = state.values.withLock { $0.active }
                activityCont.yield(active)
                return active
            }
            await supervisor.setQuickTunnelExpiryHandler { [weak supervisor] epoch in
                let routeAtExpiry = await supervisor?.activeRoute
                let stateAtExpiry = await supervisor?.state
                state.values.withLock {
                    $0.expiredEpochs.append(epoch)
                    $0.observedExpiryCallback = true
                    $0.routeAtExpiry = routeAtExpiry
                    $0.stateAtExpiry = stateAtExpiry
                }
                expiryCont.yield(epoch)
            }
            let policy = QuickTunnelGuard(isEnabled: true, requiresHostApproval: true, maxIdleSeconds: 60)
            let startTask = Task {
                try await supervisor.startQuickTunnel(
                    localPort: 8443, policyGuard: policy, startedAtUnixSeconds: 1_800_000_000, startEpoch: 7
                )
            }
            let handle = try await runner.waitForHandle(at: 0)
            handle.setTerminateGate(terminateGate)
            handle.emitStderr("INF https://\(hostname)")
            let route = try await startTask.value
            return QuickTunnelTestFixture(
                state: state,
                clockStream: clockStream,
                activityStream: activityStream,
                expiryStream: expiryStream,
                finishStreams: {
                    clockCont.finish()
                    activityCont.finish()
                    expiryCont.finish()
                },
                supervisor: supervisor,
                handle: handle,
                route: route
            )
        }
    }

    func waitFor<T: Equatable>(_ expected: T, in iterator: inout AsyncStream<T>.Iterator) async -> Bool {
        while let value = await iterator.next() {
            if value == expected { return true }
        }
        return false
    }

    actor LifecycleGate {
        private var paused = false
        private var released = false
        private var pausedWaiter: CheckedContinuation<Void, Never>?
        private var releaseWaiter: CheckedContinuation<Void, Never>?

        func pause() async {
            guard !released else { return }
            paused = true
            pausedWaiter?.resume()
            pausedWaiter = nil
            await withCheckedContinuation { continuation in
                if released { continuation.resume() } else { releaseWaiter = continuation }
            }
        }

        func waitUntilPaused() async {
            if paused { return }
            await withCheckedContinuation { pausedWaiter = $0 }
        }

        func release() {
            released = true
            pausedWaiter?.resume()
            pausedWaiter = nil
            releaseWaiter?.resume()
            releaseWaiter = nil
        }
    }

    struct GatedBinaryProvider: CloudflaredBinaryProviding {
        let gate: LifecycleGate
        func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
            await gate.pause()
            return URL(fileURLWithPath: "/usr/bin/true")
        }
    }

    struct ImmediateBinaryProvider: CloudflaredBinaryProviding {
        func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
            URL(fileURLWithPath: "/usr/bin/true")
        }
    }

    final class ToggleableBinaryProvider: CloudflaredBinaryProviding {
        let shouldFail = Mutex(false)
        func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
            if shouldFail.withLock({ $0 }) {
                throw .cloudflaredUnavailable("simulated binary failure")
            }
            return URL(fileURLWithPath: "/usr/bin/true")
        }
    }

    final class ControlledCloudflaredHandle: CloudflaredProcessHandle {
        private struct HandleState {
            var terminated = false
            var exited = false
            var status: Int32 = 0
            var waiters: [CheckedContinuation<Int32, Never>] = []
            var terminateGate: LifecycleGate?
        }

        let stderrLines: AsyncStream<String>
        private let stderrContinuation: AsyncStream<String>.Continuation
        private let state = Mutex<HandleState>(HandleState())

        init() {
            (stderrLines, stderrContinuation) = AsyncStream<String>.makeStream()
        }

        var wasTerminated: Bool { state.withLock { $0.terminated } }
        func waitUntilTerminated() async { _ = await waitUntilExit() }
        func setTerminateGate(_ gate: LifecycleGate?) { state.withLock { $0.terminateGate = gate } }
        func emitStderr(_ line: String) { stderrContinuation.yield(line) }
        func finishStderr() { stderrContinuation.finish() }
        func simulateUnexpectedExit(status: Int32) { finishProcess(status: status, terminated: false) }

        func terminate() async {
            if let gate = state.withLock({ $0.terminateGate }) { await gate.pause() }
            finishProcess(status: 0, terminated: true)
        }

        private func finishProcess(status: Int32, terminated: Bool) {
            stderrContinuation.finish()
            let waiters = state.withLock { current -> [CheckedContinuation<Int32, Never>] in
                if terminated { current.terminated = true }
                current.exited = true
                current.status = status
                let pending = current.waiters
                current.waiters.removeAll()
                return pending
            }
            for waiter in waiters { waiter.resume(returning: status) }
        }

        func waitUntilExit() async -> Int32 {
            await withCheckedContinuation { continuation in
                let immediateStatus: Int32? = state.withLock { current in
                    if current.exited { return current.status }
                    current.waiters.append(continuation)
                    return nil
                }
                if let immediateStatus { continuation.resume(returning: immediateStatus) }
            }
        }
    }

    final class ControlledCloudflaredRunner: CloudflaredProcessRunning {
        private let handles = Mutex<[ControlledCloudflaredHandle]>([])
        var launchedHandles: [ControlledCloudflaredHandle] { handles.withLock { $0 } }

        func launch(_: CloudflaredProcessLaunch) throws(NetworkAdapterError) -> any CloudflaredProcessHandle {
            let handle = ControlledCloudflaredHandle()
            handles.withLock { $0.append(handle) }
            return handle
        }

        func waitForHandle(at index: Int) async throws -> ControlledCloudflaredHandle {
            while true {
                if let found = handles.withLock({ $0.count > index ? $0[index] : nil }) { return found }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    final class EffectLog: Sendable {
        private let items = Mutex<[String]>([])
        func append(_ item: String) { items.withLock { $0.append(item) } }
        var snapshot: [String] { items.withLock { $0 } }
    }

    struct EffectRecordingDownloader: CloudflaredArchiveDownloader {
        let base: CloudflaredTestArchive
        let log: EffectLog

        func downloadArchive(from url: URL) async throws(NetworkAdapterError) -> Data {
            log.append("download")
            return try await base.downloadArchive(from: url)
        }
    }

    final class EffectRecordingQuickHandle: CloudflaredProcessHandle {
        private struct State {
            var terminated = false
            var waiter: CheckedContinuation<Int32, Never>?
        }

        let stderrLines: AsyncStream<String>
        private let log: EffectLog
        private let state = Mutex(State())

        init(log: EffectLog) {
            self.log = log
            let (stream, cont) = AsyncStream<String>.makeStream()
            stderrLines = stream
            cont.yield("INF https://law-fox.trycloudflare.com")
            cont.finish()
        }

        func terminate() async {
            let (first, waiter) = state.withLock { current -> (Bool, CheckedContinuation<Int32, Never>?) in
                guard !current.terminated else { return (false, nil) }
                current.terminated = true
                defer { current.waiter = nil }
                return (true, current.waiter)
            }
            if first { log.append("terminate") }
            waiter?.resume(returning: 0)
        }

        func waitUntilExit() async -> Int32 {
            await withCheckedContinuation { continuation in
                let done = state.withLock { current -> Bool in
                    if current.terminated { return true }
                    current.waiter = continuation
                    return false
                }
                if done { continuation.resume(returning: 0) }
            }
        }
    }

    final class EffectRecordingQuickRunner: CloudflaredProcessRunning {
        private let log: EffectLog
        init(log: EffectLog) { self.log = log }

        func launch(_: CloudflaredProcessLaunch) throws(NetworkAdapterError) -> any CloudflaredProcessHandle {
            log.append("launch")
            return EffectRecordingQuickHandle(log: log)
        }
    }
#endif
