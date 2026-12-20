import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

#if os(macOS)
    @Suite(
        "CloudflaredSupervisor Lifecycle, Cancellation, and Process Exit",
        .loopbackNetwork,
        .serialized,
        .timeLimit(.minutes(1))
    )
    struct CloudflaredLifecycleTests {
        @Test("Stopping supervisor during download or Quick startup invalidates pending start")
        func stopDuringDownloadOrQuickStartupInvalidatesPendingStart() async throws {
            let downloadGate = LifecycleGate()
            let runner = ControlledCloudflaredRunner()
            let supervisor = CloudflaredSupervisor(
                binaryProvider: GatedBinaryProvider(gate: downloadGate),
                processRunner: runner,
                clock: { 1_800_000_000 },
                quickTunnelStartupTimeoutSeconds: 5.0
            )

            let namedTask = Task {
                try await supervisor.startNamedTunnel(hostname: "mac.example.com", tunnelToken: "secret")
            }
            await downloadGate.waitUntilPaused()
            await supervisor.stop()
            await downloadGate.release()

            await #expect(throws: NetworkAdapterError.self) {
                _ = try await namedTask.value
            }
            #expect(runner.launchedHandles.isEmpty)
            #expect(await supervisor.state == .stopped)
            #expect(await supervisor.activeRoute == nil)

            let guardPolicy = QuickTunnelGuard(isEnabled: true, requiresHostApproval: true, maxIdleSeconds: 1800)
            let quickSupervisor = CloudflaredSupervisor(
                binaryProvider: ImmediateBinaryProvider(),
                processRunner: runner,
                clock: { 1_800_000_000 },
                quickTunnelStartupTimeoutSeconds: 5.0
            )
            let quickTask = Task {
                try await quickSupervisor.startQuickTunnel(localPort: 8443, policyGuard: guardPolicy)
            }
            let handle = try await runner.waitForHandle(at: 0)
            await quickSupervisor.stop()
            #expect(handle.wasTerminated)
            handle.emitStderr("INF https://stale-fox.trycloudflare.com")
            handle.finishStderr()

            await #expect(throws: NetworkAdapterError.self) {
                _ = try await quickTask.value
            }
            #expect(await quickSupervisor.state == .stopped)
            #expect(await quickSupervisor.activeRoute == nil)
        }

        @Test("Quick Tunnel stays alive during active Quick session and expires after idle")
        func quickTunnelExpiryRespectsActivityAndExpiresWhenIdle() async throws {
            let fixture = try await QuickTunnelTestFixture.start(
                hostname: "active-fox.trycloudflare.com",
                initialActive: true
            )
            defer { fixture.finishStreams() }
            #expect(fixture.route == .cloudflareQuickTunnel(hostname: "active-fox.trycloudflare.com"))

            var clockIterator = fixture.clockStream.makeAsyncIterator()
            var activityIterator = fixture.activityStream.makeAsyncIterator()
            var expiryIterator = fixture.expiryStream.makeAsyncIterator()

            fixture.state.values.withLock { $0.now += 120 }
            #expect(await waitFor(1_800_000_120, in: &clockIterator))
            #expect(await fixture.supervisor.quickTunnelExpiresAtUnixSeconds == 1_800_000_180)
            #expect(!fixture.handle.wasTerminated)
            #expect(await fixture.supervisor.activeRoute == fixture.route)
            #expect(fixture.state.values.withLock { $0.expiredEpochs.isEmpty })

            fixture.state.values.withLock { $0.active = false }
            #expect(await waitFor(false, in: &activityIterator))

            fixture.state.values.withLock { $0.now += 30 }
            #expect(await waitFor(1_800_000_150, in: &clockIterator))
            #expect(!fixture.handle.wasTerminated)
            #expect(await fixture.supervisor.activeRoute == fixture.route)
            #expect(await fixture.supervisor.quickTunnelExpiresAtUnixSeconds == 1_800_000_180)

            fixture.state.values.withLock { $0.now += 35 }
            #expect(await expiryIterator.next() == .some(7))
            #expect(fixture.handle.wasTerminated)
            #expect(await fixture.supervisor.state == .stopped)
            #expect(await fixture.supervisor.activeRoute == nil)
            #expect(fixture.state.values.withLock { $0.expiredEpochs } == [7])
        }

        @Test("Quick Tunnel expiration waits for handle termination before clearing activeRoute")
        func quickTunnelIdleExpiryWaitsForTerminationBeforeClearingActiveRoute() async throws {
            let terminateGate = LifecycleGate()
            let fixture = try await QuickTunnelTestFixture.start(
                hostname: "barrier-fox.trycloudflare.com",
                initialActive: false,
                terminateGate: terminateGate
            )
            defer { fixture.finishStreams() }

            fixture.state.values.withLock { $0.now += 65 }
            await terminateGate.waitUntilPaused()
            #expect(await fixture.supervisor.activeRoute == fixture.route)
            #expect(!fixture.handle.wasTerminated)
            #expect(fixture.state.values.withLock { $0.expiredEpochs.isEmpty })

            let secondStopFinished = Mutex(false)
            let secondStop = Task {
                await fixture.supervisor.stop()
                secondStopFinished.withLock { $0 = true }
            }
            for _ in 0 ..< 10 {
                await Task.yield()
            }
            #expect(!secondStopFinished.withLock { $0 })
            #expect(await fixture.supervisor.activeRoute == fixture.route)
            #expect(!fixture.handle.wasTerminated)

            await terminateGate.release()
            await secondStop.value
            #expect(secondStopFinished.withLock { $0 })
            var expiryIterator = fixture.expiryStream.makeAsyncIterator()
            #expect(await expiryIterator.next() == .some(7))
            #expect(fixture.handle.wasTerminated)
            #expect(await fixture.supervisor.state == .stopped)
            #expect(await fixture.supervisor.activeRoute == nil)
            #expect(fixture.state.values.withLock { $0.expiredEpochs } == [7])
        }

        @Test("Late termination from an earlier stop does not clobber a replacement tunnel")
        func lateStopTerminationDoesNotClobberReplacementTunnel() async throws {
            let runner = ControlledCloudflaredRunner()
            let supervisor = CloudflaredSupervisor(
                binaryProvider: ImmediateBinaryProvider(),
                processRunner: runner,
                clock: { 1_800_000_000 }
            )
            let restartGate = LifecycleGate()
            _ = try await supervisor.startNamedTunnel(
                hostname: "old.example.com",
                tunnelToken: "tok-old",
                startEpoch: 8
            )
            let oldHandle = try await runner.waitForHandle(at: 0)
            oldHandle.setTerminateGate(restartGate)
            let stopOldTask = Task { await supervisor.stop() }
            await restartGate.waitUntilPaused()
            let replacement = try await supervisor.startNamedTunnel(
                hostname: "new.example.com",
                tunnelToken: "tok-new",
                startEpoch: 9
            )
            await restartGate.release()
            await stopOldTask.value
            #expect(oldHandle.wasTerminated)
            #expect(await supervisor.activeRoute == replacement)
            #expect(await supervisor.state == .runningNamed(route: replacement))
        }

        @Test("Unexpected process exit notifies handler only for active generation")
        func unexpectedExitNotifiesOnlyActiveGeneration() async throws {
            let exits = Mutex<[(UInt64?, Int32)]>([])
            let runner = ControlledCloudflaredRunner()
            let supervisor = CloudflaredSupervisor(
                binaryProvider: ImmediateBinaryProvider(),
                processRunner: runner,
                clock: { 1_800_000_000 }
            )
            await supervisor.setUnexpectedExitHandler { epoch, status in
                exits.withLock { $0.append((epoch, status)) }
            }

            _ = try await supervisor.startNamedTunnel(hostname: "one.example.com", tunnelToken: "tok-1", startEpoch: 1)
            let first = try await runner.waitForHandle(at: 0)
            _ = try await supervisor.startNamedTunnel(hostname: "two.example.com", tunnelToken: "tok-2", startEpoch: 2)
            let second = try await runner.waitForHandle(at: 1)

            first.simulateUnexpectedExit(status: 9)
            try await Task.sleep(for: .milliseconds(50))
            #expect(exits.withLock { $0.isEmpty })
            #expect(await supervisor.activeRoute == .cloudflareNamedTunnel(hostname: "two.example.com"))

            second.simulateUnexpectedExit(status: 13)
            while exits.withLock({ $0.isEmpty }) {
                try await Task.sleep(for: .milliseconds(10))
            }
            let recorded = exits.withLock { $0 }
            #expect(recorded.count == 1)
            #expect(recorded.first?.0 == 2)
            #expect(recorded.first?.1 == 13)
            #expect(await supervisor.activeRoute == nil)
        }

        @Test("Quick Tunnel upgrade reads clock after awaiting expiry provider")
        func quickTunnelUpgradeReadsClockAfterExpiryProvider() async {
            let nowBox = Mutex<Int64>(1_800_000_059)
            let server = HostDualWebSocketServer(
                hostStaticKey: NoisePrivateKey(),
                peerStore: InMemoryPeerStore(),
                routeMode: .quickTunnel(
                    guard: QuickTunnelGuard(isEnabled: true, requiresHostApproval: true, maxIdleSeconds: 60),
                    startedAtUnixSeconds: 1_800_000_000
                ),
                clock: { nowBox.withLock { $0 } }
            )
            await server.setQuickTunnelExpiryProvider {
                nowBox.withLock { $0 = 1_800_000_065 }
                return 1_800_000_060
            }
            await #expect(throws: NetworkAdapterError.quickTunnelExpired) {
                _ = try await server.authorizeUpgrade(headers: [:], acceptedEpoch: 1)
            }
        }

        @Test("Client Dual-WSS accepts max-size video WireFrame including 6-byte wire header")
        func clientDualWSSAcceptsMaxSizeVideoWireFrame() async throws {
            let (server, client) = try await makeConnectedDualWSSLoopback()
            defer { Task { await client.close()
                await server.stop()
            } }
            let sessionID = try #require(await server.arbiter.waitForActiveSessionID())

            let maxVideoPayload = Data(repeating: 0xAB, count: ChannelKind.video.maxPayloadBytes)
            let frame = try WireFrame(channel: .video, payload: maxVideoPayload)
            try await server.arbiter.sendFrame(frame, forSession: sessionID)
            let received = try await client.receiveFrame()
            #expect(received.channel == .video)
            #expect(received.payload.count == ChannelKind.video.maxPayloadBytes)
        }

        @Test("Client Dual-WSS propagates media-lane disconnect to receiveFrame")
        func clientDualWSSPropagatesMediaLaneDisconnect() async throws {
            let (server, client) = try await makeConnectedDualWSSLoopback()
            defer { Task { await client.close()
                await server.stop()
            } }

            let sessionID = try #require(await server.arbiter.waitForActiveSessionID())
            let mediaChannel = try #require(await server.activeMediaChannels[sessionID])
            let receiveTask = Task { try await client.receiveFrame() }
            await mediaChannel.closeMedia()

            do {
                _ = try await runWithTimeout(seconds: 0.5) { try await receiveTask.value }
                Issue.record("Expected media disconnect to fail receiveFrame")
            } catch {
                #expect(error != .requestTimedOut)
            }
        }

        @Test("SystemCloudflaredProcessHandle bounds buffered stderr lines when unconsumed")
        func systemCloudflaredHandleBoundsBufferedStderrLines() async throws {
            let runner = SystemCloudflaredProcessRunner()
            let handle = try runner.launch(
                CloudflaredProcessLaunch(
                    executableURL: URL(fileURLWithPath: "/bin/sh"),
                    arguments: ["-c", "i=0; while [ $i -lt 400 ]; do echo line-$i >&2; i=$((i+1)); done"],
                    environment: [:]
                )
            )
            let exitCode = await handle.waitUntilExit()
            #expect(exitCode == 0)
            try await Task.sleep(for: .milliseconds(50))
            var collected: [String] = []
            for await line in handle.stderrLines {
                collected.append(line)
            }
            #expect(collected.count <= SystemCloudflaredProcessHandle.maxBufferedStderrLines)
            #expect(collected.last == "line-399")
        }
    }

    private func makeConnectedDualWSSLoopback() async throws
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

    private final class QuickTunnelTestState: Sendable {
        struct Values {
            var now: Int64 = 1_800_000_000
            var active: Bool
            var expiredEpochs: [UInt64?] = []
        }

        let values: Mutex<Values>
        init(active: Bool) { values = Mutex(Values(active: active)) }
    }

    private struct QuickTunnelTestFixture: Sendable {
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
            await supervisor.setQuickTunnelExpiryHandler { epoch in
                state.values.withLock { $0.expiredEpochs.append(epoch) }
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
                finishStreams: { clockCont.finish()
                    activityCont.finish()
                    expiryCont.finish()
                },
                supervisor: supervisor,
                handle: handle,
                route: route
            )
        }
    }

    private func waitFor<T: Equatable>(_ expected: T, in iterator: inout AsyncStream<T>.Iterator) async -> Bool {
        while let value = await iterator.next() {
            if value == expected { return true }
        }
        return false
    }

    private actor LifecycleGate {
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

    private struct GatedBinaryProvider: CloudflaredBinaryProviding {
        let gate: LifecycleGate
        func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
            await gate.pause()
            return URL(fileURLWithPath: "/usr/bin/true")
        }
    }

    private struct ImmediateBinaryProvider: CloudflaredBinaryProviding {
        func resolveBinaryURL() async throws(NetworkAdapterError) -> URL {
            URL(fileURLWithPath: "/usr/bin/true")
        }
    }

    private final class ControlledCloudflaredHandle: CloudflaredProcessHandle {
        private struct HandleState {
            var terminated = false
            var exited = false
            var status: Int32 = 0
            var waiter: CheckedContinuation<Int32, Never>?
            var terminateGate: LifecycleGate?
        }

        let stderrLines: AsyncStream<String>
        private let stderrContinuation: AsyncStream<String>.Continuation
        private let state = Mutex<HandleState>(HandleState())

        init() {
            (stderrLines, stderrContinuation) = AsyncStream<String>.makeStream()
        }

        var wasTerminated: Bool { state.withLock { $0.terminated } }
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
            let waiter = state.withLock { current -> CheckedContinuation<Int32, Never>? in
                if terminated { current.terminated = true }
                current.exited = true
                current.status = status
                defer { current.waiter = nil }
                return current.waiter
            }
            waiter?.resume(returning: status)
        }

        func waitUntilExit() async -> Int32 {
            await withCheckedContinuation { continuation in
                let immediateStatus: Int32? = state.withLock { current in
                    if current.exited { return current.status }
                    current.waiter = continuation
                    return nil
                }
                if let immediateStatus { continuation.resume(returning: immediateStatus) }
            }
        }
    }

    private final class ControlledCloudflaredRunner: CloudflaredProcessRunning {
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
#endif
