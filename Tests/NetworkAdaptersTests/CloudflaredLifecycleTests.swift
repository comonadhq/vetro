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
            defer { Task { await downloadGate.release() } }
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
            defer { Task { await terminateGate.release() } }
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

            let cancelledObserver = Task {
                await fixture.supervisor.waitForTerminationWaiterCountForTesting(99)
            }
            while await fixture.supervisor.terminationObserverCountForTesting == 0 {
                await Task.yield()
            }
            cancelledObserver.cancel()
            #expect(await cancelledObserver.value == false)
            #expect(await fixture.supervisor.terminationObserverCountForTesting == 0)

            let secondStopFinished = Mutex(false)
            let secondStop = Task {
                await fixture.supervisor.stop()
                secondStopFinished.withLock { $0 = true }
            }
            #expect(await fixture.supervisor.waitForTerminationWaiterCountForTesting(2))
            #expect(!secondStopFinished.withLock { $0 })
            #expect(await fixture.supervisor.activeRoute == fixture.route)
            #expect(!fixture.handle.wasTerminated)

            await terminateGate.release()
            await secondStop.value
            #expect(secondStopFinished.withLock { $0 })
            var expiryIterator = fixture.expiryStream.makeAsyncIterator()
            #expect(await expiryIterator.next() == .some(7))
            #expect(fixture.state.values.withLock { $0.observedExpiryCallback })
            #expect(fixture.state.values.withLock { $0.routeAtExpiry } == nil)
            #expect(fixture.state.values.withLock { $0.stateAtExpiry } == .stopped)
            #expect(fixture.handle.wasTerminated)
            #expect(await fixture.supervisor.state == .stopped)
            #expect(await fixture.supervisor.activeRoute == nil)
            #expect(fixture.state.values.withLock { $0.expiredEpochs } == [7])
        }

        @Test("Late termination preserves successful replacement and clears dead route on failed replacement")
        func lateStopTerminationHandlesReplacementSuccessAndFailure() async throws {
            let runner = ControlledCloudflaredRunner()
            let supervisor = CloudflaredSupervisor(
                binaryProvider: ImmediateBinaryProvider(),
                processRunner: runner,
                clock: { 1_800_000_000 }
            )
            let restartGate = LifecycleGate()
            defer { Task { await restartGate.release() } }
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

    extension CloudflaredLifecycleTests {
        @Test("Failed replacement binary lookup during pending stop still clears dead route")
        func failedReplacementDuringPendingStopClearsDeadRoute() async throws {
            let failProvider = ToggleableBinaryProvider()
            let failRunner = ControlledCloudflaredRunner()
            let failSupervisor = CloudflaredSupervisor(
                binaryProvider: failProvider,
                processRunner: failRunner,
                clock: { 1_800_000_000 }
            )
            let failGate = LifecycleGate()
            defer { Task { await failGate.release() } }
            _ = try await failSupervisor.startNamedTunnel(
                hostname: "stale.example.com",
                tunnelToken: "tok-stale",
                startEpoch: 10
            )
            let staleHandle = try await failRunner.waitForHandle(at: 0)
            staleHandle.setTerminateGate(failGate)
            let stopStaleTask = Task { await failSupervisor.stop() }
            await failGate.waitUntilPaused()
            failProvider.shouldFail.withLock { $0 = true }
            await #expect(throws: NetworkAdapterError.self) {
                _ = try await failSupervisor.startNamedTunnel(
                    hostname: "broken.example.com",
                    tunnelToken: "tok-broken",
                    startEpoch: 11
                )
            }
            await failGate.release()
            await stopStaleTask.value
            #expect(staleHandle.wasTerminated)
            #expect(await failSupervisor.activeRoute == nil)
            #expect(await failSupervisor.state == .stopped)
        }

        @Test("Stopping an unpublished replacement before earlier handle terminates keeps earlier route")
        func stoppingUnpublishedReplacementKeepsEarlierRouteUntilEarlierHandleTerminates() async throws {
            let gateA = LifecycleGate()
            defer { Task { await gateA.release() } }
            let runner = ControlledCloudflaredRunner()
            let supervisor = CloudflaredSupervisor(
                binaryProvider: ImmediateBinaryProvider(),
                processRunner: runner,
                clock: { 1_800_000_000 },
                quickTunnelStartupTimeoutSeconds: 5.0
            )
            let policy = QuickTunnelGuard(isEnabled: true, requiresHostApproval: true, maxIdleSeconds: 60)
            let startATask = Task {
                try await supervisor.startQuickTunnel(
                    localPort: 8443,
                    policyGuard: policy,
                    startedAtUnixSeconds: 1_800_000_000,
                    startEpoch: 1
                )
            }
            let handleA = try await runner.waitForHandle(at: 0)
            handleA.emitStderr("INF https://alpha-fox.trycloudflare.com")
            let routeA = try await startATask.value
            handleA.setTerminateGate(gateA)

            let stopATask = Task { await supervisor.stop() }
            await gateA.waitUntilPaused()
            #expect(await supervisor.activeRoute == routeA)

            let startBTask = Task {
                try await supervisor.startQuickTunnel(
                    localPort: 8443,
                    policyGuard: policy,
                    startedAtUnixSeconds: 1_800_000_000,
                    startEpoch: 2
                )
            }
            let handleB = try await runner.waitForHandle(at: 1)

            let stopBTask = Task { await supervisor.stop() }
            await handleB.waitUntilTerminated()
            let expectedStopError = NetworkAdapterError.cloudflaredUnavailable(
                "cloudflared exited before publishing a Quick Tunnel URL"
            )
            try await #require(throws: expectedStopError) {
                _ = try await startBTask.value
            }
            #expect(await supervisor.waitForCompletedTerminationCountForTesting(1))
            #expect(!handleA.wasTerminated)
            #expect(await supervisor.activeRoute == routeA)

            await gateA.release()
            await stopATask.value
            await stopBTask.value
            #expect(handleA.wasTerminated)
            #expect(await supervisor.activeRoute == nil)
            #expect(await supervisor.state == .stopped)
        }
    }
#endif
