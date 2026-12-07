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

    @Test("Held finger drag moves from touch-down point to lift point without shifting zoom viewport")
    func heldDragMovesFromDownToLiftPoint() async throws {
        let (store, transport) = try await makeConnectedStore()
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

    @Test("Blur, view-only, and Face ID lock release held picture drag and emit zero new events")
    func blurViewOnlyAndPrivacyLockReleaseDragAndBlockNewEvents() async throws {
        let lockController = FaceIDLockController(
            authPort: AlwaysValidPictureBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let (store, transport) = try await makeConnectedStore(faceIDLockController: lockController)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let dragFinger = SyntheticDirectTouch(location: CGPoint(x: 80, y: 90))
        captureView.touchesBegan([dragFinger], with: nil)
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
        await store.releaseHeldInputsForHostViewOnly()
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
        #expect(store.faceIDLockController.setLockEnabled(true))
        await store.handleScenePhaseChange(.inactive)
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

extension DirectPictureTouchTests {
    @Test("Drag lift move obeys send-time focus check")
    func dragLiftMoveObeysFocusCheck() async throws {
        let (store, transport) = try await makeConnectedStore(pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        finger.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([finger], with: nil)
        await transport.waitUntilFirstInputPaused()

        finger.location = CGPoint(x: 280, y: 90)
        view.touchesEnded([finger], with: nil)
        store.updateWorkspaceFocus(false)
        await transport.resumeFirstInput()
        await store.sendQueueTail?.value

        let sent = await transport.sentInputEvents
        let reachedLiftPoint = sent.contains { event in
            if case let .pointerMove(x, _) = event {
                return x > 0.8
            }
            return false
        }
        #expect(reachedLiftPoint == false)
    }

    @Test("Fast drag button-up stays on the drag surface revision before down dispatches")
    func dragButtonUpUsesDragSurfaceRevision() async throws {
        let (store, transport) = try await makeConnectedStore(pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }

        store.enqueueInputEvents([.pointerMove(normalizedX: 0.1, normalizedY: 0.1)])
        await transport.waitUntilFirstInputPaused()

        let info2 = try DisplaySurfaceInfo(
            displayID: 2,
            isVirtual: false,
            aspect: nil,
            width: 320,
            height: 180,
            scaleFactor: 2
        )
        try await transport.enqueueInbound(
            TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(info: info2, surfaceRevision: 2)
        )
        try await transport.enqueueInbound(
            TestVideoEncoderHelper.makeVideoWireFrame(surfaceRevision: 2, sequence: 99, isKeyframe: true)
        )
        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision != 2 {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for surface revision 2")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.readyInputSurfaceRevision == 2)

        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        finger.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([finger], with: nil)
        finger.location = CGPoint(x: 200, y: 90)
        view.touchesEnded([finger], with: nil)

        await transport.resumeFirstInput()
        await store.sendQueueTail?.value

        let inputs = await transport.sentSurfaceInputs
        let downInput = inputs.first {
            if case .pointerButton(.left, true, _, _) = $0.event {
                return true
            }
            return false
        }
        let upInput = inputs.first {
            if case .pointerButton(.left, false, _, _) = $0.event {
                return true
            }
            return false
        }
        #expect(downInput?.surfaceRevision == 2)
        #expect(upInput?.surfaceRevision == 2)
    }

    @Test("Drag lift during pending same-revision surface sync still sends button-up without lift move")
    func dragLiftDuringPendingSurfaceSyncStillReleasesButton() async throws {
        let (store, transport) = try await makeConnectedStore(pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        finger.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([finger], with: nil)
        await store.sendQueueTail?.value

        store.displayFocusState.pendingRequestID = UUID()
        #expect(store.readyInputSurfaceRevision == nil)

        finger.location = CGPoint(x: 280, y: 90)
        view.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value

        let inputs = await transport.sentSurfaceInputs
        let reachedLiftPoint = inputs.contains { input in
            if case let .pointerMove(x, _) = input.event {
                return x > 0.8
            }
            return false
        }
        let upInput = inputs.first {
            if case .pointerButton(.left, false, _, _) = $0.event {
                return true
            }
            return false
        }
        #expect(reachedLiftPoint == false)
        #expect(upInput?.surfaceRevision == 1)
        guard case let .pointerButton(.left, false, upX, upY) = upInput?.event else {
            Issue.record("Expected left button release, got \(String(describing: upInput))")
            return
        }
        #expect(abs(upX - 0.375) < 0.01)
        #expect(abs(upY - 0.5) < 0.01)
        #expect(abs(store.cursorState.normalizedPosition.x - 0.375) < 0.01)
    }

    @Test("Queued drag lift blocked before send still releases at the last dispatched coordinate")
    func queuedDragLiftBlockedBeforeSendReleasesAtLastDispatchedCoordinate() async throws {
        let (store, transport) = try await makeConnectedStore(pauseFirstInput: true)
        defer { Task { await store.disconnect(reason: "test complete") } }

        store.enqueueInputEvents([
            .pointerButton(button: .left, isDown: true, normalizedX: 0.375, normalizedY: 0.5)
        ])
        await transport.waitUntilFirstInputPaused()

        store.enqueueInputEvents([.pointerMove(normalizedX: 0.875, normalizedY: 0.5)])
        store.enqueueButtonReleases(
            [.pointerButton(button: .left, isDown: false, normalizedX: 0.875, normalizedY: 0.5)],
            preferredSurfaceRevision: 1
        )
        store.displayFocusState.pendingRequestID = UUID()
        await transport.resumeFirstInput()
        await store.sendQueueTail?.value

        let inputs = await transport.sentSurfaceInputs
        let upInput = inputs.first {
            if case .pointerButton(.left, false, _, _) = $0.event {
                return true
            }
            return false
        }
        guard case let .pointerButton(.left, false, upX, upY) = upInput?.event else {
            Issue.record("Expected left button release on paused transport, got \(inputs)")
            return
        }
        #expect(abs(upX - 0.375) < 0.01)
        #expect(abs(upY - 0.5) < 0.01)
    }

    @Test("Forwarded button release updates last dispatched pointer coordinate for later blocked cleanup")
    func forwardedButtonReleaseUpdatesLastDispatchedPointerPosition() async throws {
        let (store, transport) = try await makeConnectedStore(pauseFirstInput: false)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let view = IndirectPointerCaptureUIView(store: store)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let finger = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([finger], with: nil)
        finger.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([finger], with: nil)
        let size = view.bounds.size
        await store.handleIndirectPointerBegan(location: CGPoint(x: 120, y: 90), in: size, buttons: [.right])
        await store.handleIndirectPointerEnded(location: CGPoint(x: 200, y: 90), in: size, remainingButtons: [])

        store.displayFocusState.pendingRequestID = UUID()
        finger.location = CGPoint(x: 280, y: 90)
        view.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value

        let inputs = await transport.sentSurfaceInputs
        let leftUp = inputs.first {
            if case .pointerButton(.left, false, _, _) = $0.event {
                return true
            }
            return false
        }
        guard case let .pointerButton(.left, false, upX, upY) = leftUp?.event else {
            Issue.record("Expected left button release, got \(inputs)")
            return
        }
        #expect(abs(upX - 0.625) < 0.01)
        #expect(abs(upY - 0.5) < 0.01)
    }
}

private final class SyntheticDirectTouch: UITouch {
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
}

private struct AlwaysValidPictureBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

private extension DirectPictureTouchTests {
    func makeConnectedStore(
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
            faceIDLockController: faceIDLockController,
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let hostKey = NoisePrivateKey().publicKey
        let record = PairedHostRecord(
            hostName: "Picture Touch Mac",
            publicKeyHex: hostKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        try await store.hostStore.saveHost(record)
        await store.loadPairedHosts()
        try await store.connect(to: record)
        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision == nil {
            if ContinuousClock.now >= deadline {
                throw ProtocolError.invalidState(expected: "readyInputSurfaceRevision", actual: "nil")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        return (store, transport)
    }
}
