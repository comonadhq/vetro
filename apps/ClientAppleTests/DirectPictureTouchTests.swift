import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Direct Touch on Mac Picture", .serialized, .timeLimit(.minutes(1)))
struct DirectPictureTouchTests {
    @Test("Tap at 2x local zoom clicks the Mac point under the finger [control:picture-touch-maps-viewport]")
    func tapAtTwoXLocalZoomClicksMappedMacPoint() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.cursorState = PredictedCursorState(normalizedPosition: CGPoint(x: 0.1, y: 0.1))
        let (keyPacket, _) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)
        #expect(store.videoRenderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        store.setZoomScale(
            2.0,
            anchoringHostPoint: CGPoint(x: 0.5, y: 0.5),
            at: CGPoint(x: 160, y: 90),
            in: captureView.bounds.size
        )

        let tapLocation = CGPoint(x: 240, y: 135)
        let expected = store.cursorState.normalizedPoint(
            for: tapLocation,
            in: captureView.bounds.size,
            videoSize: store.videoRenderer.videoSize
        )
        #expect(abs(expected.x - 0.625) < 0.001)
        #expect(abs(expected.y - 0.625) < 0.001)

        let finger = SyntheticDirectTouch(location: tapLocation)
        captureView.touchesBegan([finger], with: nil)
        captureView.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value

        #expect(await transport.sentInputEvents == [
            .pointerMove(normalizedX: Float(expected.x), normalizedY: Float(expected.y)),
            .pointerButton(button: .left, isDown: true, normalizedX: Float(expected.x), normalizedY: Float(expected.y)),
            .pointerButton(button: .left, isDown: false, normalizedX: Float(expected.x), normalizedY: Float(expected.y))
        ])
    }

    @Test(
        "Held finger drag moves from touch-down point to lift point without shifting zoom viewport",
        arguments: TouchedMac.allCases
    )
    func heldDragMovesFromDownToLiftPoint(mac: TouchedMac) async throws {
        let (store, transport) = try await makeConnectedStore(mac: mac)
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.cursorState = PredictedCursorState(normalizedPosition: CGPoint(x: 0.9, y: 0.9))
        let (keyPacket, _) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)
        #expect(store.videoRenderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        store.setZoomScale(
            2.0,
            anchoringHostPoint: CGPoint(x: 0.5, y: 0.5),
            at: CGPoint(x: 160, y: 90),
            in: captureView.bounds.size
        )
        let offsetBefore = store.cursorState.viewportOffset

        let downPoint = CGPoint(x: 32, y: 45)
        let midPoint = CGPoint(x: 160, y: 90)
        let liftPoint = CGPoint(x: 240, y: 135)
        let downNorm = store.cursorState.normalizedPoint(
            for: downPoint,
            in: captureView.bounds.size,
            videoSize: store.videoRenderer.videoSize
        )
        let midNorm = store.cursorState.normalizedPoint(
            for: midPoint,
            in: captureView.bounds.size,
            videoSize: store.videoRenderer.videoSize
        )
        let liftNorm = store.cursorState.normalizedPoint(
            for: liftPoint,
            in: captureView.bounds.size,
            videoSize: store.videoRenderer.videoSize
        )

        let finger = SyntheticDirectTouch(location: downPoint)
        captureView.touchesBegan([finger], with: nil)
        try mac.saysThatTheThingMoves(to: store)
        finger.location = midPoint
        captureView.touchesMoved([finger], with: nil)
        finger.location = liftPoint
        captureView.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value

        #expect(store.cursorState.viewportOffset == offsetBefore)
        #expect(store.cursorState.isDragging == false)
        #expect(await transport.sentInputEvents == [
            .pointerMove(normalizedX: Float(downNorm.x), normalizedY: Float(downNorm.y)),
            .pointerButton(button: .left, isDown: true, normalizedX: Float(downNorm.x), normalizedY: Float(downNorm.y)),
            .pointerMove(normalizedX: Float(midNorm.x), normalizedY: Float(midNorm.y)),
            .pointerMove(normalizedX: Float(liftNorm.x), normalizedY: Float(liftNorm.y)),
            .pointerButton(button: .left, isDown: false, normalizedX: Float(liftNorm.x), normalizedY: Float(liftNorm.y))
        ])
    }

    @Test("Two-finger pan moves Mac cursor to touch point before scrolling")
    func twoFingerPanMovesPointerBeforeScroll() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.cursorState = PredictedCursorState(normalizedPosition: CGPoint(x: 0.05, y: 0.05))
        let (keyPacket, _) = try TestVideoEncoderHelper.encodeSamplePackets(codec: .h264)
        #expect(store.videoRenderer.decodeFrame(keyPacket) == .rendered(sequence: 0, isKeyframe: true))

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let f1 = SyntheticDirectTouch(location: CGPoint(x: 140, y: 90))
        let f2 = SyntheticDirectTouch(location: CGPoint(x: 180, y: 90))
        captureView.touchesBegan([f1, f2], with: nil)

        f1.location = CGPoint(x: 140, y: 110)
        f2.location = CGPoint(x: 180, y: 110)
        captureView.touchesMoved([f1, f2], with: nil)
        await store.sendQueueTail?.value

        let events = await transport.sentInputEvents
        #expect(events.count == 2)
        guard case let .pointerMove(movedX, movedY) = events.first else {
            Issue.record("Expected leading pointerMove before scroll, got \(events)")
            return
        }
        #expect(abs(movedX - 0.5) < 0.02)
        #expect(abs(movedY - Float(110.0 / 180.0)) < 0.02)
        #expect(events.last == .scroll(deltaX: 0, deltaY: 20, isPrecise: true, phase: .active(.began)))
    }

    @Test(
        "Blur, view-only, and Face ID lock release held picture drag and emit zero new events",
        arguments: TouchedMac.allCases
    )
    func blurViewOnlyAndPrivacyLockReleaseDragAndBlockNewEvents(mac: TouchedMac) async throws {
        let lockController = FaceIDLockController(
            authPort: AlwaysValidPictureBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let (store, transport) = try await makeConnectedStore(mac: mac, faceIDLockController: lockController)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let dragFinger = SyntheticDirectTouch(location: CGPoint(x: 80, y: 90))
        captureView.touchesBegan([dragFinger], with: nil)
        try mac.saysThatTheThingMoves(to: store)
        dragFinger.location = CGPoint(x: 120, y: 90)
        captureView.touchesMoved([dragFinger], with: nil)
        await store.sendQueueTail?.value
        #expect(store.pictureTouchEngine.isDragging)

        await store.setWorkspaceFocused(false)
        #expect(store.pictureTouchEngine.isDragging == false)
        let afterBlurCount = await transport.sentInputEvents.count
        let lastAfterBlur = await transport.sentInputEvents.last
        guard case .pointerButton(.left, false, _, _) = lastAfterBlur else {
            Issue.record("Expected left button release on blur, got \(String(describing: lastAfterBlur))")
            return
        }

        let blockedTap = SyntheticDirectTouch(location: CGPoint(x: 160, y: 90))
        captureView.touchesBegan([blockedTap], with: nil)
        captureView.touchesEnded([blockedTap], with: nil)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.count == afterBlurCount)

        await store.setWorkspaceFocused(true)
        store.connectionState = .connected(
            hostName: "Picture Touch Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: false
        )
        await store.releaseHeldInputsWithoutPause()
        let viewOnlyTap = SyntheticDirectTouch(location: CGPoint(x: 160, y: 90))
        captureView.touchesBegan([viewOnlyTap], with: nil)
        captureView.touchesEnded([viewOnlyTap], with: nil)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.count == afterBlurCount)

        store.connectionState = .connected(
            hostName: "Picture Touch Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: true
        )
        #expect(store.faceIDLockController.enableLock())
        await store.handleScenePhaseChange(.background)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        let lockedTap = SyntheticDirectTouch(location: CGPoint(x: 160, y: 90))
        captureView.touchesBegan([lockedTap], with: nil)
        captureView.touchesEnded([lockedTap], with: nil)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.count == afterBlurCount)
    }

    @Test("Local pinch on Mac picture updates zoomScale and suppresses direct touch events")
    func localPinchSuppressesDirectTouchAndEmitsZeroEvents() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let f1 = SyntheticDirectTouch(location: CGPoint(x: 120, y: 90))
        let f2 = SyntheticDirectTouch(location: CGPoint(x: 200, y: 90))
        captureView.touchesBegan([f1, f2], with: nil)

        captureView.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        f1.location = CGPoint(x: 90, y: 90)
        f2.location = CGPoint(x: 230, y: 90)
        captureView.touchesMoved([f1, f2], with: nil)
        captureView.handlePinch(state: .changed, scale: 2.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        captureView.handlePinch(state: .ended, scale: 2.0, location: CGPoint(x: 160, y: 90), touchCount: 2)

        captureView.touchesEnded([f1], with: nil)
        f2.location = CGPoint(x: 250, y: 90)
        captureView.touchesMoved([f2], with: nil)
        captureView.touchesEnded([f2], with: nil)
        await store.sendQueueTail?.value

        #expect(abs(store.cursorState.zoomScale - 2.0) < 0.001)
        #expect(await transport.sentInputEvents.isEmpty)
    }
}

@Suite("Double tap on the Mac picture")
struct PictureDoubleTapTests {
    @Test(
        "A second tap near the first hits the same Mac point [control:picture-double-tap]",
        arguments: [(0.3, 12.0, true), (0.6, 12.0, false), (0.3, 30.0, false)]
    )
    func secondTapHitsTheFirstPoint(delay: TimeInterval, distance: CGFloat, isSamePoint: Bool) {
        var engine = DirectPictureTouchEngine()
        var cursor = PredictedCursorState()
        let size = CGSize(width: 400, height: 250)
        let tap = { (x: CGFloat, id: Int, time: TimeInterval) -> [InputEvent] in
            let sample = [TrackpadTouchSample(id: id, location: CGPoint(x: x, y: 100))]
            _ = engine.touchesBegan(sample, at: time, containerSize: size, cursor: &cursor)
            return engine.touchesEnded(sample, at: time + 0.05, containerSize: size, videoSize: size, cursor: &cursor)
                .events
        }
        let first = tap(100, 1, 0)
        let second = tap(100 + distance, 2, delay)
        #expect(first.count == 3)
        #expect((first == second) == isSamePoint)
    }
}

final class SyntheticDirectTouch: UITouch {
    var location: CGPoint

    init(location: CGPoint) {
        self.location = location
        super.init()
    }

    override var type: UITouch.TouchType {
        .direct
    }

    override func location(in _: UIView?) -> CGPoint {
        location
    }

    override func preciseLocation(in _: UIView?) -> CGPoint {
        location
    }
}

final class SyntheticTouchEvent: UIEvent {
    private let seconds: TimeInterval

    init(at seconds: TimeInterval) {
        self.seconds = seconds
        super.init()
    }

    override var timestamp: TimeInterval {
        seconds
    }
}

extension PointerSurface {
    init(width: CGFloat, height: CGFloat) {
        let size = CGSize(width: width, height: height)
        self.init(bounds: CGRect(origin: .zero, size: size), pictureSize: size)
    }
}

private struct AlwaysValidPictureBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

extension DirectPictureTouchTests {
    func makeConnectedStore(
        mac: TouchedMac = .current,
        windowCheck: MacUnlockBiometricAuthenticator? = nil,
        faceIDLockController: FaceIDLockController = FaceIDLockController(
            preferences: InMemoryClientPreferenceBackend()
        ),
        pauseFirstInput: Bool = false
    ) async throws -> (WorkspaceStore, GatedOrderTransport) {
        let transport = GatedOrderTransport(pauseFirstInput: pauseFirstInput)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            videoRenderer: HardwareVideoRenderer(sink: TrackingDisplaySink()),
            faceIDLockController: faceIDLockController,
            macUnlockAuthenticator: windowCheck ?? MacUnlockBiometricAuthenticator(),
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        store.localProtocolFeatures = mac.features
        let hostKey = NoisePrivateKey().publicKey
        let record = PairedHostRecord(
            hostName: "Picture Touch Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil,
            biometricState: windowCheck == nil ? nil : pairedBiometrics
        )
        try await store.hostStore.saveHost(record)
        store.privacy.cover = .strong
        await store.loadPairedHosts()
        try await store.connect(to: record)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision == nil {
            if ContinuousClock.now >= deadline {
                throw ProtocolError.invalidState(expected: "readyInputSurfaceRevision", actual: "nil")
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        return (store, transport)
    }
}
