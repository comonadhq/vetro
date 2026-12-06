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

private actor ControlWritePauseGate {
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

@Suite("HostMac Display and Focus Round 3 Regressions")
@MainActor
struct HostDisplayFocusRound3Tests {
    @Test("Unplugged active display invalidates input token before displaysUpdated write completes")
    func unpluggedDisplayInvalidatesBeforeStalledDisplaysUpdatedWrite() async throws {
        let d1 = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let d2 = DisplayDescriptor(id: 2, name: "External", width: 1920, height: 1080, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [d1, d2])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeRound3Controller(
            hostKey: hostKey,
            captureDouble: captureDouble,
            vdProvider: vdProvider
        )
        let (client, sessionID) = try await pairAndGreetRound3(controller: controller, hostKey: hostKey)

        let selectReq = UUID()
        try await sendRound3Control(.selectDisplay(requestID: selectReq, displayID: 2), on: client)
        let selected = try await awaitRound3SurfaceOutcome(matching: selectReq, on: client)
        let arbiter = try #require(controller.sessionArbiter)
        let writeGate = ControlWritePauseGate()
        await writeGate.armNext()
        await arbiter.setControlWriteInterceptorForTesting { _, submit throws(NetworkAdapterError) in
            await writeGate.intercept()
            try await submit()
        }

        await captureDouble.setDisplays([d1])
        let reconfigTask = Task { @MainActor in await controller.handleSystemDisplaysReconfigured() }
        await writeGate.waitForEntry()

        let stateWhileWriteStalled = await controller.inputEngine.currentSurfaceState
        let staleInput = try SurfaceInput(
            surfaceRevision: selected.surfaceRevision,
            event: .key(scancode: 4, isDown: true, modifiers: [])
        )
        var rejectedWhileStalled = false
        do {
            try await controller.inputEngine.handleSurfaceInput(
                staleInput,
                sessionID: sessionID,
                sessionPhase: .active(peerID: "Round3 iPad", inputEnabled: true, activeDisplayID: 2)
            )
        } catch {
            rejectedWhileStalled = true
        }

        await writeGate.release()
        await arbiter.setControlWriteInterceptorForTesting(nil)
        await reconfigTask.value

        #expect(stateWhileWriteStalled == .unavailable)
        #expect(rejectedWhileStalled == true)

        await client.close()
        await controller.stopHosting()
    }

    @Test("Post-configure View-Only rollback starts immediately while View-Only control write is stalled")
    func postConfigureRollbackDoesNotWaitBehindStalledViewOnlyWrite() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeRound3Controller(
            hostKey: hostKey,
            captureDouble: captureDouble,
            vdProvider: vdProvider
        )
        let (client, _) = try await pairAndGreetRound3(controller: controller, hostKey: hostKey)

        let viewport = try ViewportPixels(width: 2360, height: 1640)
        let createReq = UUID()
        try await sendRound3Control(
            .configureVirtualDisplay(
                requestID: createReq,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        _ = try await awaitRound3SurfaceOutcome(matching: createReq, on: client)

        let arbiter = try #require(controller.sessionArbiter)
        let writeGate = ControlWritePauseGate()
        await vdProvider.armConfigurePause()
        try await sendRound3Control(
            .configureVirtualDisplay(
                requestID: UUID(),
                request: VirtualDisplayRequest(viewport: viewport, aspect: .retina16by10)
            ),
            on: client
        )
        await vdProvider.waitForConfigureEntry()

        await writeGate.armNext()
        await arbiter.setControlWriteInterceptorForTesting { _, submit throws(NetworkAdapterError) in
            await writeGate.intercept()
            try await submit()
        }
        let viewOnlyTask = Task { @MainActor in await controller.setViewOnly(true) }
        await writeGate.waitForEntry()

        await vdProvider.resumePausedConfigure()
        let rolledBackWhileStalled = await pollUntil(timeout: .milliseconds(250)) {
            await vdProvider.activeAspect == .viewport
        }

        await writeGate.release()
        await arbiter.setControlWriteInterceptorForTesting(nil)
        await viewOnlyTask.value

        #expect(rolledBackWhileStalled == true)
        #expect(await vdProvider.activeAspect == .viewport)

        await client.close()
        await controller.stopHosting()
    }

    @Test("View-Only winning during first virtual display creation restores active Focus Window with fresh token")
    func viewOnlyDuringFirstVirtualCreateRestoresFocusWindow() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let captureDouble = try HostSurfaceCaptureDouble(displays: [physical], windows: [makeNotesWindowEntry()])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeRound3Controller(
            hostKey: hostKey,
            captureDouble: captureDouble,
            vdProvider: vdProvider
        )
        let (client, _) = try await pairAndGreetRound3(controller: controller, hostKey: hostKey)

        let listReq = UUID()
        try await sendRound3Control(.listWindows(requestID: listReq), on: client)
        let windowID = try #require(await awaitRound3WindowList(matching: listReq, on: client).first?.identity)
        let focusReq = UUID()
        try await sendRound3Control(.focusWindow(requestID: focusReq, identity: windowID), on: client)
        let focused = try await awaitRound3SurfaceOutcome(matching: focusReq, on: client)

        await vdProvider.armConfigurePause()
        let reqVD = UUID()
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        try await sendRound3Control(
            .configureVirtualDisplay(
                requestID: reqVD,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        await vdProvider.waitForConfigureEntry()
        await controller.setViewOnly(true)
        await vdProvider.resumePausedConfigure()

        let reply = try await awaitRound3SurfaceOutcome(matching: reqVD, on: client)
        #expect(reply.rejection == .viewOnlyBlocked)
        #expect(await vdProvider.activeID == nil)
        guard case let .window(restoredInfo) = reply.surface else {
            Issue.record("Expected Focus Window to be restored, got \(reply)")
            return
        }
        #expect(restoredInfo.identity.windowID == 55)
        #expect(reply.surfaceRevision > focused.surfaceRevision)

        let windowGeom = try CapturedWindowFrameGeometry(
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 640, height: 400),
            contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 1280, height: 800),
            videoSize: ViewportPixels(width: 1280, height: 800)
        )
        try await captureDouble.emitActiveWindowFrame(geometry: windowGeom)
        try await waitUntilMain {
            await controller.inputEngine.activeSurfaceToken?.revision == reply.surfaceRevision
        }

        await controller.setViewOnly(false)
        let keyDown = try SurfaceInput(
            surfaceRevision: reply.surfaceRevision,
            event: .key(scancode: 4, isDown: true, modifiers: [])
        ).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: keyDown))
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

        await client.close()
        await controller.stopHosting()
    }
}

extension HostDisplayFocusRound3Tests {
    func makeNotesWindowEntry() throws -> AdvertisedWindowEntry {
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

    func awaitRound3WindowList(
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

    func pollUntil(timeout: Duration, condition: @escaping @Sendable () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }

    func makeRound3Controller(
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

    func pairAndGreetRound3(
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
            clientName: "Round3 iPad"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        _ = try await sendHelloAndAwaitWelcome(on: client, deviceName: "Round3 iPad", supportsHEVC: true)
        let sessionID = try #require(controller.activeSessionID)
        return (client, sessionID)
    }

    func sendRound3Control(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func awaitRound3SurfaceOutcome(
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
}

extension HostDisplayFocusRound3Tests {
    @Test("Reconnecting session during releaseAll is fenced and cannot acquire a virtual display lease")
    func reconnectingSessionDuringReleaseAllCannotAcquireLease() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical])
        let driver = PollingVirtualDisplayDriver(captureDouble: captureDouble)
        let manager = VetroDisplayManager(
            driver: driver,
            serialStore: InMemoryHostSerialStore(),
            removalTimeout: .milliseconds(300),
            pollInterval: .milliseconds(10)
        )
        let hostKey = NoisePrivateKey()
        let controller = try makeRound3Controller(hostKey: hostKey, captureDouble: captureDouble, vdProvider: manager)
        let (client, _) = try await pairAndGreetRound3(controller: controller, hostKey: hostKey)
        let arbiter = try #require(controller.sessionArbiter)

        let viewport = try ViewportPixels(width: 2360, height: 1640)
        let createReq = UUID()
        try await sendRound3Control(
            .configureVirtualDisplay(
                requestID: createReq,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        _ = try await awaitRound3SurfaceOutcome(matching: createReq, on: client)
        #expect(await manager.hasActiveLease == true)

        await driver.armPollPause()
        let stopTask = Task { @MainActor in await controller.stopHosting() }
        await driver.waitForPollEntry()

        let replacement = AuthenticatedPeerSession(
            sessionID: UUID(),
            peerID: "reconnecting-tunnel-peer",
            peerPublicKey: NoisePrivateKey().publicKey,
            shortAuthenticationString: "111-222",
            wasNewlyPaired: false,
            sessionState: SessionStateMachine(),
            transportKind: .cloudflareNamedTunnel
        )
        await controller.handleSessionEvent(.connected(replacement))
        await controller.handleControlMessage(
            .configureVirtualDisplay(
                requestID: UUID(),
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            sessionID: replacement.sessionID,
            on: arbiter
        )

        await driver.resumePoll()
        await stopTask.value

        #expect(controller.activeSessionID == nil)
        #expect(await manager.hasActiveLease == false)
        #expect(await driver.createCount == 1)
        await client.close()
    }

    @Test("Bounded termination still releases virtual display when capture stop hangs")
    func boundedTerminationReleasesVirtualDisplayWhenCaptureStopHangs() async throws {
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
        let controller = try makeRound3Controller(hostKey: hostKey, captureDouble: captureDouble, vdProvider: manager)
        let (client, _) = try await pairAndGreetRound3(controller: controller, hostKey: hostKey)

        let viewport = try ViewportPixels(width: 2360, height: 1640)
        let createReq = UUID()
        try await sendRound3Control(
            .configureVirtualDisplay(
                requestID: createReq,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        _ = try await awaitRound3SurfaceOutcome(matching: createReq, on: client)
        #expect(await manager.hasActiveLease == true)

        let stopGate = ControlWritePauseGate()
        await stopGate.armNext()
        await captureDouble.setOnStopHook {
            await stopGate.intercept()
        }

        let finished = Mutex(false)
        let quitTask = Task { @MainActor in
            await controller.stopHosting(teardownDeadline: ContinuousClock.now + .milliseconds(180))
            finished.withLock { $0 = true }
        }
        try await waitUntilMain(timeout: .seconds(2)) {
            finished.withLock { $0 }
        }
        let finishedBeforeCaptureStopUnblocked = finished.withLock { $0 }
        let receipt = controller.lastVirtualDisplayReleaseReceipt
        await stopGate.release()
        await quitTask.value

        #expect(finishedBeforeCaptureStopUnblocked == true)
        #expect(receipt == .removed)
        #expect(await manager.hasActiveLease == false)
        await client.close()
    }
}
