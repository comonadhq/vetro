import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
import VirtualDisplayRuntime
@testable import VetroHost

@Suite("HostMac Display and Focus Hardening Regressions")
@MainActor
struct HostDisplayFocusHardeningTests {
    @Test("Headless Host advertises interactive policy while gating HID and notifies Client on passive recovery")
    func headlessHostAdvertisesPolicyAndPassiveRecoveryNotifiesClient() async throws {
        let captureDouble = HostSurfaceCaptureDouble(displays: [])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, sessionID) = try await pairAndGreet(
            controller: controller,
            hostKey: hostKey,
            expectInputEnabled: true
        )

        #expect(controller.hasReadySurface == false)
        #expect(await isPhaseInputEnabled(controller.server?.sessionPhase(for: sessionID)) == false)

        let reqVD = UUID()
        let viewport = try ViewportPixels(width: 1440, height: 900)
        try await sendControl(
            .configureVirtualDisplay(
                requestID: reqVD,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        let created = try await awaitSurfaceOutcome(matching: reqVD, on: client)
        guard case let .display(info) = created.surface else {
            Issue.record("Expected virtual display on headless Host, got \(created)")
            return
        }
        #expect(info.isVirtual == true)
        #expect(await isPhaseInputEnabled(controller.server?.sessionPhase(for: sessionID)) == true)
        await client.close()
        await controller.stopHosting()

        let recoveryDisplay = DisplayDescriptor(id: 10, name: "External", width: 1280, height: 720, scaleFactor: 2)
        let deniedCapture = HostSurfaceCaptureDouble(displays: [recoveryDisplay])
        await deniedCapture.setListFailure(.screenRecordingPermissionDenied)
        let deniedHostKey = NoisePrivateKey()
        let deniedController = try makeController(
            hostKey: deniedHostKey,
            captureDouble: deniedCapture,
            vdProvider: StubVirtualDisplayProvider(captureDouble: deniedCapture)
        )
        let (deniedClient, _) = try await pairAndGreet(
            controller: deniedController,
            hostKey: deniedHostKey,
            expectInputEnabled: false
        )
        await deniedCapture.setListFailure(nil)
        let selectReq = UUID()
        try await sendControl(.selectDisplay(requestID: selectReq, displayID: 10), on: deniedClient)
        let selected = try await awaitSurfaceOutcome(matching: selectReq, on: deniedClient)
        #expect(selected.surfaceRevision > 0)
        let inputUpdate = try await awaitInputEnabledUpdate(on: deniedClient)
        #expect(inputUpdate == true)

        await deniedClient.close()
        await deniedController.stopHosting()
    }

    @Test("SystemWindowGeometryChecker detects occlusion by covering menus and floating panels")
    func windowGeometryCheckerDetectsNonZeroLayerOcclusion() throws {
        let identity = try WindowIdentity(windowID: 55, ownerPID: 420, catalogRevision: 2)
        let token = try SurfaceToken(sessionID: UUID(), revision: 3)
        let geom = try WindowInputGeometry(
            identity: identity,
            surface: token,
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 640, height: 400),
            contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 1280, height: 800),
            videoSize: ViewportPixels(width: 1280, height: 800)
        )
        let floatingPanel = SystemWindowSnapshot(
            windowID: 901,
            ownerPID: 700,
            layer: 3,
            bounds: CGRect(x: 150, y: 150, width: 180, height: 180)
        )
        let popupMenu = SystemWindowSnapshot(
            windowID: 902,
            ownerPID: 420,
            layer: 101,
            bounds: CGRect(x: 400, y: 120, width: 200, height: 220)
        )
        let target = SystemWindowSnapshot(
            windowID: 55,
            ownerPID: 420,
            layer: 0,
            bounds: CGRect(x: 100, y: 100, width: 640, height: 400)
        )
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [popupMenu, floatingPanel, target],
            frontmostPID: 420,
            geometry: geom,
            target: .pointer(GlobalPointerPoint(x: 200, y: 200))
        ) == .occluded)
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [popupMenu, floatingPanel, target],
            frontmostPID: 420,
            geometry: geom,
            target: .pointer(GlobalPointerPoint(x: 450, y: 180))
        ) == .occluded)
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [popupMenu, floatingPanel, target],
            frontmostPID: 420,
            geometry: geom,
            target: .pointer(GlobalPointerPoint(x: 110, y: 110))
        ) == .valid)
    }

    @Test("Unplugging the active display invalidates its surface and falls back or becomes unavailable")
    func unpluggingActiveDisplayInvalidatesSurfaceAndFallsBack() async throws {
        let d1 = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let d2 = DisplayDescriptor(id: 2, name: "External", width: 1920, height: 1080, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [d1, d2])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, _) = try await pairAndGreet(
            controller: controller,
            hostKey: hostKey,
            expectInputEnabled: true
        )

        let selectReq = UUID()
        try await sendControl(.selectDisplay(requestID: selectReq, displayID: 2), on: client)
        let selected = try await awaitSurfaceOutcome(matching: selectReq, on: client)
        guard case let .display(activeInfo) = selected.surface else {
            Issue.record("Expected display 2 active, got \(selected)")
            return
        }
        #expect(activeInfo.displayID == 2)

        let sawInvalidatedBeforeStop = Mutex(false)
        await captureDouble.setOnStopHook {
            let state = await controller.inputEngine.currentSurfaceState
            sawInvalidatedBeforeStop.withLock { $0 = (state == .unavailable) }
        }
        await captureDouble.setDisplays([d1])
        await controller.handleSystemDisplaysReconfigured()
        #expect(sawInvalidatedBeforeStop.withLock { $0 } == true)
        guard case let .display(fallbackInfo) = controller.activeSurfaceOutcome?.surface else {
            Issue.record("Expected fallback to display 1 after unplug")
            return
        }
        #expect(fallbackInfo.displayID == 1)
        #expect((controller.activeSurfaceOutcome?.surfaceRevision ?? 0) > selected.surfaceRevision)

        let replacementToken = Mutex<SurfaceToken?>(nil)
        await captureDouble.setOnStopHook {
            await MainActor.run { _ = controller.beginSurfaceOperation() }
            if let sid = await MainActor.run(body: { controller.activeSessionID }),
               let token = try? await controller.inputEngine.beginSurfaceChange(sessionID: sid, reason: .selection) {
                _ = await controller.inputEngine.commitSurface(
                    .display(surface: token, id: 1, bounds: .defaultBounds),
                    token: token
                )
                replacementToken.withLock { $0 = token }
            }
        }
        await captureDouble.setDisplays([])
        await controller.handleSystemDisplaysReconfigured()
        #expect(await controller.inputEngine.activeSurfaceToken == replacementToken.withLock { $0 })

        await controller.handleSystemDisplaysReconfigured()
        #expect(controller.activeSurfaceOutcome?.surface == .unavailable(.noDisplays))
        #expect(await controller.inputEngine.currentSurfaceState == .unavailable)

        await client.close()
        await controller.stopHosting()
    }

    @Test("Virtual display mutation closes input first and rolls back mode if View-Only wins")
    func virtualDisplayMutationClosesInputBeforeConfigureAndRollsBackOnViewOnly() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, _) = try await pairAndGreet(
            controller: controller,
            hostKey: hostKey,
            expectInputEnabled: true
        )

        let keyDown = try SurfaceInput(surfaceRevision: 1, event: .key(scancode: 4, isDown: true, modifiers: []))
            .encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: keyDown))
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

        let sawClosedBeforeConfigure = Mutex(false)
        await vdProvider.setBeforeConfigureHook {
            let held = await controller.inputEngine.hasHeldInputs
            let state = await controller.inputEngine.currentSurfaceState
            sawClosedBeforeConfigure.withLock { $0 = !held && state == .unavailable }
        }
        let reqCreate = UUID()
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        try await sendControl(
            .configureVirtualDisplay(
                requestID: reqCreate,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        _ = try await awaitSurfaceOutcome(matching: reqCreate, on: client)
        #expect(sawClosedBeforeConfigure.withLock { $0 } == true)

        await vdProvider.setBeforeConfigureHook(nil)
        await vdProvider.armConfigurePause()
        let reqMode = UUID()
        try await sendControl(
            .configureVirtualDisplay(
                requestID: reqMode,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .retina16by10)
            ),
            on: client
        )
        await vdProvider.waitForConfigureEntry()
        let viewOnlyTask = Task { @MainActor in await controller.setViewOnly(true) }
        try await Task.sleep(for: .milliseconds(20))
        await vdProvider.resumePausedConfigure()
        let modeReply = try await awaitSurfaceOutcome(matching: reqMode, on: client)
        await viewOnlyTask.value

        #expect(modeReply.rejection == .viewOnlyBlocked)
        #expect(await vdProvider.activeAspect == .viewport)
        #expect(await modeReply.surfaceRevision == (controller.inputEngine.activeSurfaceToken?.revision))

        await controller.setViewOnly(false)
        let resumedKey = try SurfaceInput(
            surfaceRevision: modeReply.surfaceRevision,
            event: .key(scancode: 4, isDown: true, modifiers: [])
        ).encode()
        try await client.sendFrame(WireFrame(channel: .input, payload: resumedKey))
        try await waitUntilMain { await controller.inputEngine.hasHeldInputs }

        await client.close()
        await controller.stopHosting()
    }

    @Test("Stale Focus Window geometry event does not publish after updateSurfaceRevision rejects it")
    func staleWindowGeometryEventDoesNotPublishWhenCoordinatorStreamChanged() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let entry = try AdvertisedWindowEntry(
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
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical], windows: [entry])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = try makeController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, sessionID) = try await pairAndGreet(
            controller: controller,
            hostKey: hostKey,
            expectInputEnabled: true
        )

        let listReq = UUID()
        try await sendControl(.listWindows(requestID: listReq), on: client)
        let advertisedID = try #require(await awaitWindowList(matching: listReq, on: client).first?.identity)
        let focusReq = UUID()
        try await sendControl(.focusWindow(requestID: focusReq, identity: advertisedID), on: client)
        let focused = try await awaitSurfaceOutcome(matching: focusReq, on: client)
        let originalStreamID = try #require(controller.surfaceState.activeWindowStreamID)
        let arbiter = try #require(controller.sessionArbiter)

        await controller.captureCoordinator.stop(ownerID: sessionID)
        let resized = try CapturedWindowFrameGeometry(
            windowFrameGlobalPoints: SurfaceRect(x: 140, y: 100, width: 800, height: 500),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: 800, height: 500),
            contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: 1600, height: 1000),
            videoSize: ViewportPixels(width: 1600, height: 1000)
        )
        await controller.handleWindowGeometryEvent(
            ownerID: sessionID,
            streamID: originalStreamID,
            geometry: resized,
            entry: entry,
            on: arbiter
        )
        #expect(controller.activeSurfaceOutcome?.surfaceRevision == focused.surfaceRevision)

        await client.close()
        await controller.stopHosting()
    }
}

extension HostDisplayFocusHardeningTests {
    @Test("Quit finishes within bounded deadline while virtual display creation is stuck in flight")
    func quitFinishesWithinBoundedDeadlineWhileVirtualCreateIsInFlight() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical])
        let driver = StuckCreateVirtualDisplayDriver()
        let manager = VetroDisplayManager(
            driver: driver,
            serialStore: InMemoryHostSerialStore(),
            removalTimeout: .milliseconds(120),
            pollInterval: .milliseconds(10)
        )
        let hostKey = NoisePrivateKey()
        let controller = try HostSessionController(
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
            virtualDisplayManager: manager,
            windowGeometryChecker: AlwaysValidWindowGeometryChecker(),
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        let (client, _) = try await pairAndGreet(controller: controller, hostKey: hostKey, expectInputEnabled: true)

        let reqCreate = UUID()
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        try await sendControl(
            .configureVirtualDisplay(
                requestID: reqCreate,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        await driver.waitForCreateEntry()

        let finished = Mutex(false)
        let quitTask = Task { @MainActor in
            await controller.shutdownForTermination()
            finished.withLock { $0 = true }
        }
        try await waitUntilMain(timeout: .seconds(2)) {
            finished.withLock { $0 }
        }
        let completedBeforeCreateResumed = finished.withLock { $0 }
        let receiptDuringStuckCreate = controller.lastVirtualDisplayReleaseReceipt
        await driver.resumeCreate()
        await quitTask.value
        try await waitUntilMain(timeout: .seconds(2)) {
            await driver.releasedCount() == 1
        }

        #expect(completedBeforeCreateResumed == true)
        #expect(receiptDuringStuckCreate == .pendingRemoval([]))
        #expect(await manager.hasActiveLease == false)
        #expect(await driver.releasedCount() == 1)
        await client.close()
    }
}

extension HostDisplayFocusHardeningTests {
    func makeController(
        hostKey: NoisePrivateKey,
        captureDouble: HostSurfaceCaptureDouble,
        vdProvider: StubVirtualDisplayProvider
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
        hostKey: NoisePrivateKey,
        expectInputEnabled: Bool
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
            clientName: "Hardening iPad"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        let inputEnabled = try await sendHelloAndAwaitWelcome(
            on: client,
            deviceName: "Hardening iPad",
            supportsHEVC: true
        )
        #expect(inputEnabled == expectInputEnabled)
        let sessionID = try #require(controller.activeSessionID)
        return (client, sessionID)
    }

    func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    func awaitSurfaceOutcome(matching requestID: UUID, on client: ClientQuicTransport) async throws -> SurfaceOutcome {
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

    func awaitInputEnabledUpdate(on client: ClientQuicTransport) async throws -> Bool {
        for _ in 0 ..< 16 {
            guard let frame = await receiveFrameWithTimeout(on: client, timeout: .milliseconds(300)) else {
                break
            }
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload),
                  case let .setInputEnabled(enabled) = message
            else { continue }
            return enabled
        }
        throw CaptureError.streamFailed("missing setInputEnabled update")
    }

    func awaitWindowList(matching requestID: UUID, on client: ClientQuicTransport) async throws -> [WindowDescriptor] {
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

    func isPhaseInputEnabled(_ phase: SessionPhase?) -> Bool {
        if case let .active(_, inputEnabled, _) = phase {
            return inputEnabled
        }
        return false
    }
}
