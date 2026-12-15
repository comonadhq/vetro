import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Trackpad Content Pinch Zoom", .serialized, .timeLimit(.minutes(1)))
struct ContentZoomPinchTests {
    @Test("Trackpad pinch emits contentZoom phases with unchanged local zoom [control:trackpad-content-pinch]")
    func trackpadPinchEmitsContentZoomWithoutChangingLocalZoom() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        #expect(trackpadView.gestureRecognizers?.contains(where: { $0 is UIPinchGestureRecognizer }) == true)
        #expect(trackpadView.pinchGestureRecognizer.cancelsTouchesInView == false)

        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.5)
        trackpadView.handleContentPinch(state: .changed, scale: 1.0)
        trackpadView.handleContentPinch(state: .ended, scale: 1.0)
        await store.sendQueueTail?.value

        #expect(store.cursorState.zoomScale == 1.0)
        let events = await transport.sentInputEvents
        #expect(events.count == 4)
        #expect(events[0] == .contentZoom(phase: .began, magnificationDelta: 0))
        guard case let .contentZoom(.changed, spreadDelta) = events[1],
              case let .contentZoom(.changed, pinchDelta) = events[2],
              case let .contentZoom(.ended, endDelta) = events[3]
        else {
            Issue.record("Unexpected content zoom sequence: \(events)")
            return
        }
        #expect(spreadDelta > 0.35)
        #expect(pinchDelta < -0.35)
        #expect(abs(spreadDelta + pinchDelta) < 0.001)
        #expect(abs(endDelta) < 0.001)
    }

    @Test("Picture pinch updates local zoomScale and emits zero contentZoom events")
    func picturePinchUpdatesLocalZoomAndEmitsZeroContentZoom() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let captureView = IndirectPointerCaptureUIView(store: store)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        captureView.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        captureView.handlePinch(state: .changed, scale: 2.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        captureView.handlePinch(state: .ended, scale: 2.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        await store.sendQueueTail?.value

        #expect(abs(store.cursorState.zoomScale - 2.0) < 0.001)
        #expect(await transport.sentInputEvents.isEmpty)
    }

    @Test("View-only, blur, and Face ID privacy lock emit zero contentZoom events on trackpad pinch")
    func gatedStatesEmitZeroContentZoomEvents() async throws {
        let lockController = FaceIDLockController(
            authPort: PinchBiometricPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let (store, transport) = try await makeConnectedStore(faceIDLockController: lockController)
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        store.connectionState = .connected(
            hostName: "Pinch Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: false
        )
        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.6)
        trackpadView.handleContentPinch(state: .ended, scale: 1.6)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.isEmpty)

        store.connectionState = .connected(
            hostName: "Pinch Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: true
        )
        await store.setWorkspaceFocused(false)
        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.6)
        trackpadView.handleContentPinch(state: .ended, scale: 1.6)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.isEmpty)

        await store.setWorkspaceFocused(true)
        #expect(store.faceIDLockController.enableLock())
        await store.handleScenePhaseChange(.inactive)
        #expect(store.faceIDLockController.shouldBlockVideoFrames)

        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.6)
        trackpadView.handleContentPinch(state: .ended, scale: 1.6)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.isEmpty)
    }

    @Test("ContentZoomPinchTracker rejects invalid scales and emits cancelled cleanly")
    func trackerRejectsInvalidScalesAndCancelsCleanly() {
        var tracker = ContentZoomPinchTracker()
        #expect(tracker.handlePinch(state: .began, scale: 0).isEmpty)
        #expect(tracker.handlePinch(state: .began, scale: .nan).isEmpty)
        #expect(tracker.handlePinch(state: .changed, scale: 1.5).isEmpty)

        #expect(tracker.handlePinch(state: .began, scale: 1.0) == [.contentZoom(phase: .began, magnificationDelta: 0)])
        #expect(tracker.handlePinch(state: .changed, scale: .infinity).isEmpty)
        #expect(tracker.handlePinch(state: .cancelled, scale: 1.0) == [
            .contentZoom(phase: .cancelled, magnificationDelta: 0)
        ])
        #expect(tracker.isActive == false)
    }

    @Test("Hold-and-drag keeps priority over trackpad pinch for its touch sequence")
    func holdDragKeepsPriorityOverTrackpadPinch() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let anchor = PinchDirectTouch(location: CGPoint(x: 80, y: 90))
        trackpadView.touchesBegan([anchor], with: nil)
        _ = store.trackpadEngine.evaluateHoldTimer(
            at: CACurrentMediaTime() + TrackpadGestureEngine.holdCueDurationSeconds + 0.05,
            cursor: &store.cursorState
        )
        #expect(store.trackpadEngine.isHoldCueArmed)

        let dragFinger = PinchDirectTouch(location: CGPoint(x: 140, y: 90))
        trackpadView.touchesBegan([dragFinger], with: nil)
        #expect(trackpadView.gestureRecognizerShouldBegin(trackpadView.pinchGestureRecognizer) == false)
        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.5)
        #expect(store.trackpadEngine.isHoldCueArmed)

        dragFinger.location = CGPoint(x: 200, y: 90)
        trackpadView.touchesMoved([dragFinger], with: nil)
        #expect(store.trackpadEngine.isDragging)
        #expect(trackpadView.gestureRecognizerShouldBegin(trackpadView.pinchGestureRecognizer) == false)

        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.8)
        trackpadView.handleContentPinch(state: .ended, scale: 1.8)
        #expect(store.trackpadEngine.isDragging)

        trackpadView.touchesEnded([dragFinger], with: nil)
        #expect(trackpadView.gestureRecognizerShouldBegin(trackpadView.pinchGestureRecognizer) == false)
        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.5)
        trackpadView.touchesEnded([anchor], with: nil)
        #expect(trackpadView.gestureRecognizerShouldBegin(trackpadView.pinchGestureRecognizer))
        await store.sendQueueTail?.value

        let eventsDuringDrag = await transport.sentInputEvents
        #expect(containsContentZoom(in: eventsDuringDrag) == false)
        #expect(containsLeftButton(isDown: true, in: eventsDuringDrag))
        #expect(containsLeftButton(isDown: false, in: eventsDuringDrag))

        let countBeforeFreshPinch = eventsDuringDrag.count
        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.4)
        trackpadView.handleContentPinch(state: .ended, scale: 1.4)
        await store.sendQueueTail?.value

        let allEvents = await transport.sentInputEvents
        let freshEvents = Array(allEvents.dropFirst(countBeforeFreshPinch))
        #expect(freshEvents.count == 3)
        guard case .contentZoom(.began, _) = freshEvents.first else {
            Issue.record("Expected fresh contentZoom after drag touches lifted, got \(freshEvents)")
            return
        }
    }

    @Test("Surface fallback suppresses active trackpad content pinch and in-flight finger sequence")
    func surfaceFallbackSuppressesActiveTrackpadPinchAndFingerSequence() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.3)
        await store.sendQueueTail?.value

        try await switchToDisplaySurfaceRevision(2, store: store, transport: transport)
        trackpadView.handleContentPinch(state: .changed, scale: 1.8)
        trackpadView.handleContentPinch(state: .ended, scale: 1.8)
        await store.sendQueueTail?.value
        #expect(await !transport.sentSurfaceInputs.contains { $0.surfaceRevision == 2 })

        let finger = PinchDirectTouch(location: CGPoint(x: 120, y: 90))
        trackpadView.touchesBegan([finger], with: nil)
        try await switchToDisplaySurfaceRevision(3, store: store, transport: transport)
        trackpadView.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value
        #expect(await !transport.sentSurfaceInputs.contains { $0.surfaceRevision == 3 })

        trackpadView.handleContentPinch(state: .began, scale: 1.0)
        trackpadView.handleContentPinch(state: .changed, scale: 1.4)
        trackpadView.handleContentPinch(state: .ended, scale: 1.4)
        await store.sendQueueTail?.value
        #expect(await transport.sentSurfaceInputs.contains { input in
            input.surfaceRevision == 3 && {
                if case .contentZoom(.changed, _) = input.event {
                    return true
                }
                return false
            }()
        })
    }

    @Test(
        "Trackpad pinch yields to multi-finger swipes [control:pinch-yields-to-swipes]"
    )
    func trackpadPinchYieldsToMultiFingerSwipes() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        #expect(trackpadView.editingInteractionConfiguration == .none)

        let f1 = PinchDirectTouch(location: CGPoint(x: 80, y: 140))
        let f2 = PinchDirectTouch(location: CGPoint(x: 130, y: 140))
        let f3 = PinchDirectTouch(location: CGPoint(x: 180, y: 140))
        trackpadView.touchesBegan([f1, f2, f3], with: nil)
        #expect(trackpadView.gestureRecognizerShouldBegin(trackpadView.pinchGestureRecognizer) == false)
        trackpadView.handleContentPinch(state: .began, scale: 1.0, touchCount: 3)
        trackpadView.handleContentPinch(state: .changed, scale: 1.4, touchCount: 3)

        f1.location = CGPoint(x: 80, y: 76)
        f2.location = CGPoint(x: 130, y: 76)
        f3.location = CGPoint(x: 180, y: 76)
        trackpadView.touchesMoved([f1, f2, f3], with: nil)
        trackpadView.touchesEnded([f1, f2, f3], with: nil)

        let q1 = PinchDirectTouch(location: CGPoint(x: 60, y: 90))
        let q2 = PinchDirectTouch(location: CGPoint(x: 110, y: 90))
        let q3 = PinchDirectTouch(location: CGPoint(x: 160, y: 90))
        let q4 = PinchDirectTouch(location: CGPoint(x: 210, y: 90))
        trackpadView.touchesBegan([q1, q2, q3, q4], with: nil)
        #expect(trackpadView.gestureRecognizerShouldBegin(trackpadView.pinchGestureRecognizer) == false)
        trackpadView.handleContentPinch(state: .began, scale: 1.0, touchCount: 4)
        trackpadView.handleContentPinch(state: .changed, scale: 1.5, touchCount: 4)
        q1.location = CGPoint(x: 0, y: 90)
        q2.location = CGPoint(x: 46, y: 90)
        q3.location = CGPoint(x: 96, y: 90)
        q4.location = CGPoint(x: 146, y: 90)
        trackpadView.touchesMoved([q1, q2, q3, q4], with: nil)
        trackpadView.touchesEnded([q1, q2, q3, q4], with: nil)
        await store.sendQueueTail?.value

        let events = await transport.sentInputEvents
        #expect(containsContentZoom(in: events) == false)
        #expect(events.contains(.systemAction(.missionControl)))
        #expect(events.contains(.systemAction(.spaceRight)))
    }

    private func containsContentZoom(in events: [InputEvent]) -> Bool {
        events.contains {
            if case .contentZoom = $0 {
                return true
            }
            return false
        }
    }

    private func containsLeftButton(isDown expected: Bool, in events: [InputEvent]) -> Bool {
        events.contains {
            if case let .pointerButton(.left, isDown, _, _) = $0 {
                return isDown == expected
            }
            return false
        }
    }
}

private final class PinchDirectTouch: UITouch {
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

private struct PinchBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .authenticated
    }
}

private extension ContentZoomPinchTests {
    func makeConnectedStore(
        faceIDLockController: FaceIDLockController = FaceIDLockController(
            preferences: InMemoryClientPreferenceBackend()
        )
    ) async throws -> (WorkspaceStore, GatedOrderTransport) {
        let transport = GatedOrderTransport(pauseFirstInput: false)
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
            hostName: "Pinch Mac",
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

    func switchToDisplaySurfaceRevision(
        _ revision: UInt64,
        store: WorkspaceStore,
        transport: GatedOrderTransport
    ) async throws {
        let info = try DisplaySurfaceInfo(
            displayID: UInt32(revision),
            isVirtual: false,
            aspect: nil,
            width: 320,
            height: 180,
            scaleFactor: 2
        )
        try await transport.enqueueInbound(
            TestVideoEncoderHelper.makeDisplaySurfaceWireFrame(info: info, surfaceRevision: revision)
        )
        try await transport.enqueueInbound(
            TestVideoEncoderHelper.makeVideoWireFrame(
                surfaceRevision: revision,
                sequence: UInt64(90 + revision),
                isKeyframe: true
            )
        )
        let deadline = ContinuousClock.now + .seconds(2)
        while store.readyInputSurfaceRevision != revision {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for surface revision \(revision)")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.readyInputSurfaceRevision == revision)
    }
}

extension ContentZoomPinchTests {
    @Test("Trackpad pinch cancels and promotes to swipe on third finger [control:pinch-promotes-to-swipe]")
    func trackpadPinchPromotesToSwipeWhenThirdFingerLands() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let f1 = PinchDirectTouch(location: CGPoint(x: 80, y: 140))
        let f2 = PinchDirectTouch(location: CGPoint(x: 130, y: 140))
        trackpadView.touchesBegan([f1, f2], with: nil)
        trackpadView.handleContentPinch(state: .began, scale: 1.0, touchCount: 2)
        let f3 = PinchDirectTouch(location: CGPoint(x: 180, y: 140))
        trackpadView.touchesBegan([f3], with: nil)
        f1.location = CGPoint(x: 80, y: 72)
        f2.location = CGPoint(x: 130, y: 72)
        f3.location = CGPoint(x: 180, y: 72)
        trackpadView.touchesMoved([f1, f2, f3], with: nil)
        trackpadView.touchesEnded([f1, f2, f3], with: nil)

        let g1 = PinchDirectTouch(location: CGPoint(x: 100, y: 90))
        let g2 = PinchDirectTouch(location: CGPoint(x: 140, y: 90))
        trackpadView.touchesBegan([g1, g2], with: nil)
        trackpadView.handleContentPinch(state: .began, scale: 1.0, touchCount: 2)
        trackpadView.handleContentPinch(state: .changed, scale: 1.2, touchCount: 3)
        let g3 = PinchDirectTouch(location: CGPoint(x: 180, y: 90))
        let g4 = PinchDirectTouch(location: CGPoint(x: 220, y: 90))
        trackpadView.touchesBegan([g3, g4], with: nil)
        g1.location = CGPoint(x: 36, y: 90)
        g2.location = CGPoint(x: 76, y: 90)
        g3.location = CGPoint(x: 116, y: 90)
        g4.location = CGPoint(x: 156, y: 90)
        trackpadView.touchesMoved([g1, g2, g3, g4], with: nil)
        trackpadView.touchesEnded([g1, g2, g3, g4], with: nil)
        await store.sendQueueTail?.value

        let events = await transport.sentInputEvents
        let cancelIndices = events.indices.filter {
            if case .contentZoom(.cancelled, _) = events[$0] { return true }
            return false
        }
        let missionIndex = events.firstIndex(of: .systemAction(.missionControl))
        let spaceIndex = events.firstIndex(of: .systemAction(.spaceRight))
        #expect(cancelIndices.count == 2)
        #expect(missionIndex != nil)
        #expect(spaceIndex != nil)
        if let firstCancel = cancelIndices.first, let missionIndex {
            #expect(firstCancel < missionIndex)
        }
        if let lastCancel = cancelIndices.last, let spaceIndex {
            #expect(lastCancel < spaceIndex)
        }
    }
}
