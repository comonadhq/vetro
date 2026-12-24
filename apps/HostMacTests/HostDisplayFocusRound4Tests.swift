import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import Synchronization
import Testing
import VirtualDisplayRuntime
@testable import NetworkAdapters
@testable import VetroHost

private actor Round4PauseGate {
    private var armed = false
    private var entered = false
    private var enteredContinuation: CheckedContinuation<Void, Never>?
    private var resumeContinuation: CheckedContinuation<Void, Never>?

    func armNext() {
        armed = true
        entered = false
    }

    func intercept() async {
        guard armed else { return }
        armed = false
        if let waiter = enteredContinuation {
            enteredContinuation = nil
            waiter.resume()
        } else {
            entered = true
        }
        await withCheckedContinuation { continuation in
            resumeContinuation = continuation
        }
    }

    func waitForEntry() async {
        if entered {
            entered = false
            return
        }
        await withCheckedContinuation { continuation in
            enteredContinuation = continuation
        }
    }

    func release() {
        resumeContinuation?.resume()
        resumeContinuation = nil
    }
}

@Suite("HostMac Display and Focus Round 4 Regressions")
@MainActor
struct HostDisplayFocusRound4Tests {
    @Test("Stale Focus Window rollback after reconnect preserves replacement session window stream ID and callbacks")
    func staleWindowRollbackDoesNotOverwriteReplacementWindowStreamID() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let entry = try makeWindowEntry()
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical], windows: [entry])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, _) = try await pairAndGreet(controller: controller, hostKey: hostKey)
        let arbiter = try #require(controller.sessionArbiter)

        let listReq = UUID()
        try await sendControl(.listWindows(requestID: listReq), on: client)
        let windowID = try #require(await awaitWindowList(matching: listReq, on: client).first?.identity)
        let focusReq = UUID()
        try await sendControl(.focusWindow(requestID: focusReq, identity: windowID), on: client)
        let focused = try await awaitSurfaceOutcome(matching: focusReq, on: client)
        let replacementStreamID = try #require(controller.surfaceState.activeWindowStreamID)

        let stalePlan = ViewOnlyRollbackPlan(invalidatedSurface: true, restoreTarget: .window(entry))
        await controller.publishViewOnlyRollbackOutcome(
            stalePlan,
            requestID: UUID(),
            opEpoch: controller.surfaceState.surfaceOperationEpoch &- 1,
            sessionID: UUID(),
            on: arbiter
        )

        #expect(controller.surfaceState.activeWindowStreamID == replacementStreamID)

        let initialGeom = try CapturedWindowFrameGeometry(
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 640, height: 400),
            contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 1280, height: 800),
            videoSize: ViewportPixels(width: 1280, height: 800)
        )
        let resizedGeom = try CapturedWindowFrameGeometry(
            windowFrameGlobalPoints: SurfaceRect(x: 120, y: 100, width: 800, height: 500),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 500),
            contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 1600, height: 1000),
            videoSize: ViewportPixels(width: 1600, height: 1000)
        )
        try await captureDouble.emitActiveWindowFrame(geometry: initialGeom)
        try await waitUntilMain {
            await controller.inputEngine.activeSurfaceToken?.revision == focused.surfaceRevision
        }
        try await captureDouble.emitActiveWindowFrame(geometry: resizedGeom)
        try await waitUntilMain {
            (controller.activeSurfaceOutcome?.surfaceRevision ?? 0) > focused.surfaceRevision
        }

        await client.close()
        await controller.stopHosting()
    }

    @Test("Disconnect releases virtual display even when capture stop hangs")
    func disconnectReleasesVirtualDisplayWhenCaptureStopHangs() async throws {
        let fixture = try await startSessionWithVirtualDisplay()
        fixture.controller.teardownStepCap = .milliseconds(20)
        let stopGate = Round4PauseGate()
        await stopGate.armNext()
        await fixture.captureDouble.setOnStopHook { await stopGate.intercept() }

        let disconnectTask = Task { @MainActor in
            await fixture.controller.handleSessionEvent(
                .disconnected(
                    sessionID: fixture.sessionID,
                    peerPublicKey: NoisePrivateKey().publicKey,
                    wasPreempted: false
                )
            )
        }
        try await waitUntilMain(timeout: .seconds(2)) {
            fixture.controller.lastVirtualDisplayReleaseReceipt == .removed
        }
        let leaseAfterDisconnect = await fixture.manager.hasActiveLease
        let receiptAfterDisconnect = fixture.controller.lastVirtualDisplayReleaseReceipt
        await stopGate.release()
        await disconnectTask.value

        #expect(leaseAfterDisconnect == false)
        #expect(receiptAfterDisconnect == .removed)
        await fixture.client.close()
        await fixture.controller.stopHosting()
    }

    @Test("Preemption releases prior virtual display even when capture stop hangs")
    func preemptionReleasesVirtualDisplayWhenCaptureStopHangs() async throws {
        let fixture = try await startSessionWithVirtualDisplay()
        fixture.controller.teardownStepCap = .milliseconds(20)
        let stopGate = Round4PauseGate()
        await stopGate.armNext()
        await fixture.captureDouble.setOnStopHook { await stopGate.intercept() }

        let replacement = AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: "preempting-peer",
            peerPublicKey: NoisePrivateKey().publicKey,
            shortAuthenticationString: "333-444",
            wasNewlyPaired: false,
            sessionState: SessionStateMachine(),
            transportKind: .localNetwork
        )
        let preemptTask = Task { @MainActor in
            await fixture.controller.handleSessionEvent(.connected(replacement))
        }
        try await waitUntilMain(timeout: .seconds(2)) {
            fixture.controller.lastVirtualDisplayReleaseReceipt == .removed
        }
        let leaseAfterPreempt = await fixture.manager.hasActiveLease
        let receiptAfterPreempt = fixture.controller.lastVirtualDisplayReleaseReceipt
        await stopGate.release()
        await preemptTask.value

        #expect(leaseAfterPreempt == false)
        #expect(receiptAfterPreempt == .removed)
        await fixture.client.close()
        await fixture.controller.stopHosting()
    }

    @Test("Quit reserves deadline budget for releaseAll when input teardown stalls")
    func quitReservesBudgetForReleaseAllWhenInputTeardownStalls() async throws {
        let fixture = try await startSessionWithVirtualDisplay()
        let policyGate = Round4PauseGate()
        await policyGate.armNext()
        let blockerTask = Task { @MainActor in
            await fixture.controller.serializeOnInputPolicyQueue {
                await policyGate.intercept()
            }
        }
        await policyGate.waitForEntry()

        let finished = Mutex(false)
        let quitTask = Task { @MainActor in
            await fixture.controller.stopHosting(teardownDeadline: ContinuousClock.now + .milliseconds(250))
            finished.withLock { $0 = true }
        }
        try await waitUntilMain(timeout: .seconds(2)) {
            finished.withLock { $0 }
        }
        let finishedWhileInputStalled = finished.withLock { $0 }
        let receiptWhileInputStalled = fixture.controller.lastVirtualDisplayReleaseReceipt
        let leaseWhileInputStalled = await fixture.manager.hasActiveLease
        await policyGate.release()
        await blockerTask.value
        await quitTask.value

        #expect(finishedWhileInputStalled == true)
        #expect(receiptWhileInputStalled == .removed)
        #expect(leaseWhileInputStalled == false)
        await fixture.client.close()
    }

    @Test("Superseding monitor switch during unplug capture stop still publishes displaysUpdated")
    func supersedingSwitchDuringUnplugCaptureStopStillPublishesDisplaysUpdated() async throws {
        let d1 = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let d2 = DisplayDescriptor(id: 2, name: "External", width: 1920, height: 1080, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [d1, d2])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, _) = try await pairAndGreet(controller: controller, hostKey: hostKey)

        let selectReq = UUID()
        try await sendControl(.selectDisplay(requestID: selectReq, displayID: 2), on: client)
        _ = try await awaitSurfaceOutcome(matching: selectReq, on: client)

        await captureDouble.setOnStopHook {
            await MainActor.run { _ = controller.beginSurfaceOperation() }
        }
        await captureDouble.setDisplays([d1])
        await controller.handleSystemDisplaysReconfigured()

        let updatedDisplays = await awaitDisplaysUpdated(on: client)
        #expect(updatedDisplays == [d1])

        await client.close()
        await controller.stopHosting()
    }

    @Test("Disconnect releases virtual display within shared deadline when input teardown stalls")
    func disconnectReleasesVirtualDisplayWhenInputTeardownStalls() async throws {
        let fixture = try await startSessionWithVirtualDisplay()
        fixture.controller.teardownStepCap = .milliseconds(20)
        let policyGate = Round4PauseGate()
        await policyGate.armNext()
        let blockerTask = Task { @MainActor in
            await fixture.controller.serializeOnInputPolicyQueue {
                await policyGate.intercept()
            }
        }
        await policyGate.waitForEntry()

        let disconnectTask = Task { @MainActor in
            await fixture.controller.handleSessionEvent(
                .disconnected(
                    sessionID: fixture.sessionID,
                    peerPublicKey: NoisePrivateKey().publicKey,
                    wasPreempted: false
                )
            )
        }
        try await waitUntilMain(timeout: .seconds(2)) {
            fixture.controller.lastVirtualDisplayReleaseReceipt == .removed
        }
        let leaseWhileInputStalled = await fixture.manager.hasActiveLease
        let receiptWhileInputStalled = fixture.controller.lastVirtualDisplayReleaseReceipt
        await policyGate.release()
        await blockerTask.value
        await disconnectTask.value

        #expect(leaseWhileInputStalled == false)
        #expect(receiptWhileInputStalled == .removed)
        await fixture.client.close()
        await fixture.controller.stopHosting()
    }

    @Test("Overlapping display removal during unplug capture stop publishes refreshed display list")
    func overlappingDisplayRemovalPublishesRefreshedDisplayList() async throws {
        let d1 = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let d2 = DisplayDescriptor(id: 2, name: "Side", width: 1920, height: 1080, scaleFactor: 2)
        let d3 = DisplayDescriptor(id: 3, name: "Top", width: 2560, height: 1440, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [d1, d2, d3])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, _) = try await pairAndGreet(controller: controller, hostKey: hostKey)

        let selectReq = UUID()
        try await sendControl(.selectDisplay(requestID: selectReq, displayID: 3), on: client)
        _ = try await awaitSurfaceOutcome(matching: selectReq, on: client)

        await captureDouble.setOnStopHook {
            await captureDouble.setDisplays([d1])
        }
        await captureDouble.setDisplays([d1, d2])
        await controller.handleSystemDisplaysReconfigured()

        let updatedDisplays = await awaitDisplaysUpdated(on: client)
        #expect(updatedDisplays == [d1])

        await client.close()
        await controller.stopHosting()
    }
}

private struct VirtualSessionFixture {
    let controller: HostSessionController
    let manager: VetroDisplayManager
    let captureDouble: HostSurfaceCaptureDouble
    let client: ClientQuicTransport
    let sessionID: UUID
}

extension HostDisplayFocusRound4Tests {
    private func startSessionWithVirtualDisplay() async throws -> VirtualSessionFixture {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical])
        let driver = PollingVirtualDisplayDriver(captureDouble: captureDouble)
        let manager = VetroDisplayManager(
            driver: driver,
            serialStore: InMemoryHostSerialStore(),
            removalTimeout: .milliseconds(250),
            pollInterval: .milliseconds(10)
        )
        let hostKey = NoisePrivateKey()
        let controller = try makeController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: manager)
        let (client, sessionID) = try await pairAndGreet(controller: controller, hostKey: hostKey)
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        let createReq = UUID()
        try await sendControl(
            .configureVirtualDisplay(
                requestID: createReq,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        _ = try await awaitSurfaceOutcome(matching: createReq, on: client)
        #expect(await manager.hasActiveLease == true)
        return VirtualSessionFixture(
            controller: controller,
            manager: manager,
            captureDouble: captureDouble,
            client: client,
            sessionID: sessionID
        )
    }

    func makeWindowEntry() throws -> AdvertisedWindowEntry {
        try AdvertisedWindowEntry(
            descriptor: WindowDescriptor(
                identity: WindowIdentity(windowID: 55, ownerPID: 420, catalogRevision: 1),
                title: "Notes",
                applicationName: "Notes",
                bundleID: "com.apple.Notes",
                availability: .visible
            ),
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
            scaleFactor: 2
        )
    }

    func makeController(
        hostKey: NoisePrivateKey,
        captureDouble: HostSurfaceCaptureDouble,
        vdProvider: any VirtualDisplayProviding
    ) throws -> HostSessionController {
        try HostSessionController(
            hostStaticKey: hostKey,
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            captureSource: captureDouble,
            encoderFactory: { _ in ScriptedKeyframeEncoder(keyframeFlags: [true]) },
            inputInjector: StubHIDInjector(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            displayBoundsResolver: { _ in .defaultBounds },
            virtualDisplayManager: vdProvider,
            windowGeometryChecker: AlwaysValidWindowGeometryChecker(),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
    }

    func pairAndGreet(
        controller: HostSessionController,
        hostKey: NoisePrivateKey
    ) async throws -> (ClientQuicTransport, UUID) {
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let offer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let client = ClientQuicTransport()
        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: offer.ticket.preSharedKey,
            clientName: "Round4 iPad"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        _ = try await sendHelloAndAwaitWelcome(on: client, deviceName: "Round4 iPad", supportsHEVC: true)
        let sessionID = try #require(controller.activeSessionID)
        return (client, sessionID)
    }

    func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func awaitSurfaceOutcome(
        matching requestID: UUID,
        on client: ClientQuicTransport
    ) async throws -> SurfaceOutcome {
        for _ in 0 ..< 16 {
            let frame = try await client.receiveFrame()
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload),
                  case let .surfaceChanged(outcome) = message,
                  outcome.requestID == requestID
            else { continue }
            return outcome
        }
        throw CaptureError.streamFailed("missing surfaceChanged for \(requestID)")
    }

    func awaitWindowList(
        matching requestID: UUID,
        on client: ClientQuicTransport
    ) async throws -> [WindowDescriptor] {
        for _ in 0 ..< 16 {
            let frame = try await client.receiveFrame()
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload),
                  case let .windowList(id, _, windows) = message,
                  id == requestID
            else { continue }
            return windows
        }
        throw CaptureError.streamFailed("missing windowList for \(requestID)")
    }

    func awaitDisplaysUpdated(on client: ClientQuicTransport) async -> [DisplayDescriptor]? {
        for _ in 0 ..< 16 {
            guard let frame = await receiveFrameWithTimeout(on: client, timeout: .milliseconds(250)) else {
                return nil
            }
            if frame.channel == .control,
               let message = try? ControlMessage.decode(frame.payload),
               case let .displaysUpdated(displays) = message {
                return displays
            }
        }
        return nil
    }
}
