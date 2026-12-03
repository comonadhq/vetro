import CapturePipeline
import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("HostMac Vetro Display, Multi-Monitor, Focus Window, and View-Only Tests")
@MainActor
struct HostDisplayAndFocusTests {
    @Test("Vetro Display creates, switches live 16:10, and tears down [control:vd-host-virtual-lifecycle]")
    func virtualDisplayLifecycleModeApplyAndQuitTeardown() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = makeDisplayController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, sessionID) = try await pairAndGreet(controller: controller, hostKey: hostKey)

        let reqCreate = UUID()
        let viewport = try ViewportPixels(width: 2360, height: 1640)
        try await sendControl(
            .configureVirtualDisplay(
                requestID: reqCreate,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        let created = try await awaitSurfaceOutcome(matching: reqCreate, on: client)
        guard case let .display(createdInfo) = created.surface else {
            Issue.record("Expected virtual display surface, got \(created)")
            return
        }
        #expect(createdInfo.isVirtual == true && createdInfo.displayID == 777 && createdInfo.aspect == .viewport)
        #expect(controller.activeSessionID == sessionID)

        let req16by10 = UUID()
        try await sendControl(
            .configureVirtualDisplay(
                requestID: req16by10,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .retina16by10)
            ),
            on: client
        )
        let switched = try await awaitSurfaceOutcome(matching: req16by10, on: client)
        guard case let .display(switchedInfo) = switched.surface else {
            Issue.record("Expected 16:10 display surface, got \(switched)")
            return
        }
        #expect(switchedInfo.displayID == createdInfo.displayID)
        #expect(switchedInfo.width == 1920 && switchedInfo.height == 1200)

        await vdProvider.setFailNextApply(true)
        let reqRejected = UUID()
        try await sendControl(
            .configureVirtualDisplay(
                requestID: reqRejected,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        let rejected = try await awaitSurfaceOutcome(matching: reqRejected, on: client)
        #expect(rejected.rejection == .modeApplyRejected && rejected.surfaceRevision > switched.surfaceRevision)

        await controller.shutdownForTermination()
        #expect(await vdProvider.releaseAllCount == 1)
        #expect(controller.lastVirtualDisplayReleaseReceipt == .removed)
        await client.close()
    }

    @Test("Zero displays enters unavailable and View-Only blocks Vetro Display [control:vd-host-viewonly]")
    func zeroDisplaysUnavailableAndViewOnlyPolicy() async throws {
        let captureDouble = HostSurfaceCaptureDouble(displays: [])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = makeDisplayController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, _) = try await pairAndGreet(controller: controller, hostKey: hostKey, expectInputEnabled: true)

        #expect(controller.hasReadySurface == false)
        #expect(controller.activeSurfaceOutcome?.surface == .unavailable(.noDisplays))

        let display1 = DisplayDescriptor(id: 10, name: "External", width: 1280, height: 720, scaleFactor: 2)
        await captureDouble.setDisplays([display1])
        await controller.setViewOnly(true)

        let reqVD = UUID()
        let viewport = try ViewportPixels(width: 1200, height: 800)
        try await sendControl(
            .configureVirtualDisplay(
                requestID: reqVD,
                request: VirtualDisplayRequest(viewport: viewport, aspect: .viewport)
            ),
            on: client
        )
        let vdReply = try await awaitSurfaceOutcome(matching: reqVD, on: client)
        #expect(vdReply.rejection == .viewOnlyBlocked)

        let reqSelect = UUID()
        try await sendControl(.selectDisplay(requestID: reqSelect, displayID: 10), on: client)
        let selected = try await awaitSurfaceOutcome(matching: reqSelect, on: client)
        guard case let .display(info) = selected.surface else {
            Issue.record("Expected passive physical display switch in View-Only, got \(selected)")
            return
        }
        #expect(info.displayID == 10 && controller.isViewOnly == true)

        await client.close()
        await controller.stopHosting()
    }

    @Test("Focus Window validates catalog, rejects stale IDs, and falls back on close [control:vd-host-focus-window]")
    func focusWindowValidationAndInactiveFallback() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let initialID = try WindowIdentity(windowID: 55, ownerPID: 420, catalogRevision: 1)
        let desc = try WindowDescriptor(
            identity: initialID,
            title: "Terminal",
            applicationName: "Terminal",
            bundleID: "com.apple.Terminal",
            availability: .visible
        )
        let entry = try AdvertisedWindowEntry(
            descriptor: desc,
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
            scaleFactor: 2
        )
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical], windows: [entry])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = makeDisplayController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, _) = try await pairAndGreet(controller: controller, hostKey: hostKey)

        let staleReq = UUID()
        let staleID = try WindowIdentity(windowID: 55, ownerPID: 420, catalogRevision: 99)
        try await sendControl(.focusWindow(requestID: staleReq, identity: staleID), on: client)
        let staleReply = try await awaitSurfaceOutcome(matching: staleReq, on: client)
        #expect(staleReply.rejection == .staleWindowCatalog)

        let listReq = UUID()
        try await sendControl(.listWindows(requestID: listReq), on: client)
        let windowList = try await awaitWindowList(matching: listReq, on: client)
        let advertisedID = try #require(windowList.first?.identity)

        let focusReq = UUID()
        try await sendControl(.focusWindow(requestID: focusReq, identity: advertisedID), on: client)
        let focused = try await awaitSurfaceOutcome(matching: focusReq, on: client)
        guard case let .window(winInfo) = focused.surface else {
            Issue.record("Expected focused window surface, got \(focused)")
            return
        }
        #expect(winInfo.identity == advertisedID)

        await captureDouble.triggerActiveWindowInactive()
        let fallbackOutcome = try await awaitUnsolicitedSurfaceOutcome(on: client)
        guard case let .display(fallbackInfo) = fallbackOutcome.surface else {
            Issue.record("Expected fallback to physical display on window close, got \(fallbackOutcome)")
            return
        }
        #expect(fallbackInfo.displayID == 1)

        await client.close()
        await controller.stopHosting()
    }

    @Test("SystemWindowGeometryChecker rejects occluded points, moved bounds, and unfocused apps")
    func systemWindowGeometryCheckerFailClosed() throws {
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
        let covering = SystemWindowSnapshot(
            windowID: 999,
            ownerPID: 800,
            layer: 0,
            bounds: CGRect(x: 150, y: 150, width: 200, height: 200)
        )
        let target = SystemWindowSnapshot(
            windowID: 55,
            ownerPID: 420,
            layer: 0,
            bounds: CGRect(x: 100, y: 100, width: 640, height: 400)
        )
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [covering, target],
            frontmostPID: 420,
            geometry: geom,
            target: .pointer(GlobalPointerPoint(x: 200, y: 200))
        ) == .occluded)
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [covering, target],
            frontmostPID: 420,
            geometry: geom,
            target: .pointer(GlobalPointerPoint(x: 120, y: 120))
        ) == .valid)
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [covering, target],
            frontmostPID: 800,
            geometry: geom,
            target: .frontmostApplication
        ) == .notFrontmost)
        let moved = SystemWindowSnapshot(
            windowID: 55,
            ownerPID: 420,
            layer: 0,
            bounds: CGRect(x: 125, y: 100, width: 640, height: 400)
        )
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [moved],
            frontmostPID: 420,
            geometry: geom,
            target: .frontmostApplication
        ) == .geometryChanged)
    }

    @Test("SystemWindowGeometryChecker validates current system pointer for scroll targets")
    func systemWindowGeometryCheckerValidatesCurrentPointer() throws {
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
        let target = SystemWindowSnapshot(
            windowID: 55,
            ownerPID: 420,
            layer: 0,
            bounds: CGRect(x: 100, y: 100, width: 640, height: 400)
        )
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [target],
            frontmostPID: 420,
            currentPointer: GlobalPointerPoint(x: 900, y: 700),
            geometry: geom,
            target: .currentPointer
        ) == .occluded)
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [target],
            frontmostPID: 420,
            currentPointer: GlobalPointerPoint(x: 120, y: 120),
            geometry: geom,
            target: .currentPointer
        ) == .valid)
        #expect(SystemWindowGeometryChecker.evaluate(
            windows: [target],
            frontmostPID: 420,
            currentPointer: nil,
            geometry: geom,
            target: .currentPointer
        ) == .occluded)
    }
}

extension HostDisplayAndFocusTests {
    @Test("Focus Window stays fenced across multiple resizes and still falls back on close")
    func focusWindowMultipleResizesAndCloseKeepPairingAndFallback() async throws {
        let physical = DisplayDescriptor(id: 1, name: "Built-in", width: 1280, height: 800, scaleFactor: 2)
        let entry = try makeSampleWindowEntry(windowID: 55, ownerPID: 420)
        let captureDouble = HostSurfaceCaptureDouble(displays: [physical], windows: [entry])
        let vdProvider = StubVirtualDisplayProvider(captureDouble: captureDouble)
        let hostKey = NoisePrivateKey()
        let controller = makeDisplayController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
        let (client, _) = try await pairAndGreet(controller: controller, hostKey: hostKey)

        let listReq = UUID()
        try await sendControl(.listWindows(requestID: listReq), on: client)
        let advertisedID = try #require(await awaitWindowList(matching: listReq, on: client).first?.identity)

        let focusReq = UUID()
        try await sendControl(.focusWindow(requestID: focusReq, identity: advertisedID), on: client)
        let focused = try await awaitSurfaceOutcome(matching: focusReq, on: client)

        try await captureDouble.emitActiveWindowFrame(
            geometry: makeWindowGeom(x: 100, y: 100, width: 640, height: 400),
            timestampUs: 1000
        )
        #expect(try await awaitVideoPacket(on: client).surfaceRevision == focused.surfaceRevision)

        let staleReq = UUID()
        let staleID = try WindowIdentity(windowID: 55, ownerPID: 420, catalogRevision: 99)
        try await sendControl(.focusWindow(requestID: staleReq, identity: staleID), on: client)
        let staleReply = try await awaitSurfaceOutcome(matching: staleReq, on: client)
        #expect(staleReply.rejection == .staleWindowCatalog)
        #expect(staleReply.surfaceRevision == focused.surfaceRevision)

        try await captureDouble.emitActiveWindowFrame(
            geometry: makeWindowGeom(x: 140, y: 100, width: 800, height: 500),
            timestampUs: 2000
        )
        let resize1 = try await awaitUnsolicitedSurfaceOutcome(on: client)
        #expect(resize1.surfaceRevision == focused.surfaceRevision + 1)
        #expect(try await awaitVideoPacket(on: client).surfaceRevision == resize1.surfaceRevision)

        try await captureDouble.emitActiveWindowFrame(
            geometry: makeWindowGeom(x: 200, y: 160, width: 900, height: 600),
            timestampUs: 3000
        )
        let resize2 = try await awaitUnsolicitedSurfaceOutcome(on: client)
        #expect(resize2.surfaceRevision == resize1.surfaceRevision + 1)
        #expect(try await awaitVideoPacket(on: client).surfaceRevision == resize2.surfaceRevision)

        await captureDouble.triggerActiveWindowInactive()
        let closedFallback = try await awaitUnsolicitedSurfaceOutcome(on: client)
        guard case let .display(info) = closedFallback.surface else {
            Issue.record("Expected fallback to physical display after resized window close, got \(closedFallback)")
            return
        }
        #expect(info.displayID == 1)

        await client.close()
        await controller.stopHosting()
    }

    private func makeSampleWindowEntry(windowID: UInt32, ownerPID: Int32) throws -> AdvertisedWindowEntry {
        let id = try WindowIdentity(windowID: windowID, ownerPID: ownerPID, catalogRevision: 1)
        let desc = try WindowDescriptor(
            identity: id,
            title: "Terminal",
            applicationName: "Terminal",
            bundleID: "com.apple.Terminal",
            availability: .visible
        )
        return try AdvertisedWindowEntry(
            descriptor: desc,
            windowFrameGlobalPoints: SurfaceRect(x: 100, y: 100, width: 640, height: 400),
            scaleFactor: 2
        )
    }

    private func makeWindowGeom(
        x: Double,
        y: Double,
        width: Double,
        height: Double
    ) throws -> CapturedWindowFrameGeometry {
        let videoWidth = UInt32(width * 2)
        let videoHeight = UInt32(height * 2)
        return try CapturedWindowFrameGeometry(
            windowFrameGlobalPoints: SurfaceRect(x: x, y: y, width: width, height: height),
            contentInWindowPoints: SurfaceRect(x: 0, y: 0, width: width, height: height),
            contentInVideoPixels: SurfaceRect(x: 0, y: 0, width: Double(videoWidth), height: Double(videoHeight)),
            videoSize: ViewportPixels(width: videoWidth, height: videoHeight)
        )
    }

    func makeDisplayController(
        hostKey: NoisePrivateKey,
        captureDouble: HostSurfaceCaptureDouble,
        vdProvider: StubVirtualDisplayProvider
    ) -> HostSessionController {
        HostSessionController(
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
            windowGeometryChecker: AlwaysValidWindowGeometryChecker()
        )
    }

    private func pairAndGreet(
        controller: HostSessionController,
        hostKey: NoisePrivateKey,
        expectInputEnabled: Bool = true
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
            clientName: "Display iPad"
        )
        try await waitUntilMain { controller.isSharingBadgeVisible }
        let inputEnabled = try await sendHelloAndAwaitWelcome(
            on: client,
            deviceName: "Display iPad",
            supportsHEVC: true
        )
        #expect(inputEnabled == expectInputEnabled)
        let sessionID = try #require(controller.activeSessionID)
        return (client, sessionID)
    }

    private func sendControl(_ message: ControlMessage, on client: ClientQuicTransport) async throws {
        try await client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }

    private func awaitSurfaceOutcome(matching requestID: UUID, on client: ClientQuicTransport) async throws
        -> SurfaceOutcome {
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

    private func awaitUnsolicitedSurfaceOutcome(on client: ClientQuicTransport) async throws -> SurfaceOutcome {
        for _ in 0 ..< 16 {
            let frame = try await client.receiveFrame()
            guard frame.channel == .control,
                  let message = try? ControlMessage.decode(frame.payload),
                  case let .surfaceChanged(outcome) = message,
                  outcome.requestID == nil
            else { continue }
            return outcome
        }
        throw CaptureError.streamFailed("missing unsolicited surfaceChanged")
    }

    private func awaitVideoPacket(on client: ClientQuicTransport) async throws -> VideoFramePacket {
        for _ in 0 ..< 16 {
            let frame = try await client.receiveFrame()
            guard frame.channel == .video,
                  let packet = try? VideoFramePacket.decode(frame.payload)
            else { continue }
            return packet
        }
        throw CaptureError.streamFailed("missing video packet")
    }

    private func awaitWindowList(matching requestID: UUID, on client: ClientQuicTransport) async throws
        -> [WindowDescriptor] {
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
}
