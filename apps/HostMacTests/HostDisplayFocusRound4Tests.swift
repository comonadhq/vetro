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
        let controller = makeController(hostKey: hostKey, captureDouble: captureDouble, vdProvider: vdProvider)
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
}

extension HostDisplayFocusRound4Tests {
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
}
