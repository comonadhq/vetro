import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Full-Screen Trackpad Mode", .serialized, .timeLimit(.minutes(1)))
struct FullScreenTrackpadModeTests {
    @Test("Full-screen defaults to direct touch when Trackpad mode is off [control:fullscreen-trackpad-default-direct]")
    func fullScreenDefaultsToDirectTouchWhenOff() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        #expect(store.isFullScreenTrackpadMode == false)

        store.cursorState = PredictedCursorState(normalizedPosition: CGPoint(x: 0.1, y: 0.1))
        let view = IndirectPointerCaptureUIView(
            store: store,
            isRelativeTrackpadModeActive: store.isFullScreenTrackpadMode
        )
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let finger = SyntheticDirectTouch(location: CGPoint(x: 240, y: 135))
        view.touchesBegan([finger], with: nil)
        view.touchesEnded([finger], with: nil)
        await store.sendQueueTail?.value

        #expect(await transport.sentInputEvents == [
            .pointerMove(normalizedX: 0.75, normalizedY: 0.75),
            .pointerButton(button: .left, isDown: true, normalizedX: 0.75, normalizedY: 0.75),
            .pointerButton(button: .left, isDown: false, normalizedX: 0.75, normalizedY: 0.75)
        ])
    }

    @Test("Trackpad mode moves relatively and clicks at cursor [control:fullscreen-trackpad-relative-move-click]")
    func trackpadModeMovesRelativelyWithoutJumpAndClicksAtCursor() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.cursorState = PredictedCursorState(normalizedPosition: CGPoint(x: 0.25, y: 0.25))
        store.setFullScreenTrackpadMode(true)
        #expect(store.isFullScreenTrackpadMode)

        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: true)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let swipe = SyntheticDirectTouch(location: CGPoint(x: 280, y: 140))
        view.touchesBegan([swipe], with: nil)
        swipe.location = CGPoint(x: 260, y: 140)
        view.touchesMoved([swipe], with: nil)
        view.touchesEnded([swipe], with: nil)

        let tap = SyntheticDirectTouch(location: CGPoint(x: 300, y: 170))
        view.touchesBegan([tap], with: nil)
        view.touchesEnded([tap], with: nil)
        await store.sendQueueTail?.value

        let events = await transport.sentInputEvents
        #expect(events.count == 3)
        guard case let .pointerMove(movedX, movedY) = events.first else {
            Issue.record("Expected relative pointerMove, got \(events)")
            return
        }
        let expectedX = Float(0.25 + (-20.0 * 1.15) / 320.0)
        #expect(abs(movedX - expectedX) < 0.002)
        #expect(abs(movedY - 0.25) < 0.002)
        #expect(events[1] == .pointerButton(button: .left, isDown: true, normalizedX: movedX, normalizedY: movedY))
        #expect(events[2] == .pointerButton(button: .left, isDown: false, normalizedX: movedX, normalizedY: movedY))
    }

    @Test("Trackpad mode handles drag, right-click, scroll, and swipes [control:fullscreen-trackpad-gestures]")
    func trackpadModeSupportsDragRightClickScrollAndSwipes() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.cursorState = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        store.setFullScreenTrackpadMode(true)

        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: true)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let r1 = SyntheticDirectTouch(location: CGPoint(x: 100, y: 80))
        let r2 = SyntheticDirectTouch(location: CGPoint(x: 130, y: 80))
        view.touchesBegan([r1, r2], with: nil)
        view.touchesEnded([r1, r2], with: nil)

        let anchor = SyntheticDirectTouch(location: CGPoint(x: 80, y: 90))
        let now = CACurrentMediaTime()
        view.touchesBegan([anchor], with: nil)
        view.evaluateRelativeHoldTimer(at: now + TrackpadGestureEngine.holdCueDurationSeconds + 0.1)
        #expect(store.trackpadEngine.isHoldCueArmed)
        #expect(view.gestureRecognizerShouldBegin(view.pinchGestureRecognizer) == false)

        let dragFinger = SyntheticDirectTouch(location: CGPoint(x: 140, y: 90))
        view.touchesBegan([dragFinger], with: nil)
        dragFinger.location = CGPoint(x: 180, y: 90)
        view.touchesMoved([dragFinger], with: nil)
        #expect(store.trackpadEngine.isDragging)
        view.touchesEnded([dragFinger, anchor], with: nil)

        let s1 = SyntheticDirectTouch(location: CGPoint(x: 120, y: 90))
        let s2 = SyntheticDirectTouch(location: CGPoint(x: 160, y: 90))
        view.touchesBegan([s1, s2], with: nil)
        s1.location = CGPoint(x: 120, y: 120)
        s2.location = CGPoint(x: 160, y: 120)
        view.touchesMoved([s1, s2], with: nil)
        view.touchesEnded([s1, s2], with: nil)

        let m1 = SyntheticDirectTouch(location: CGPoint(x: 100, y: 140))
        let m2 = SyntheticDirectTouch(location: CGPoint(x: 140, y: 140))
        let m3 = SyntheticDirectTouch(location: CGPoint(x: 180, y: 140))
        view.touchesBegan([m1, m2, m3], with: nil)
        m1.location = CGPoint(x: 100, y: 70)
        m2.location = CGPoint(x: 140, y: 70)
        m3.location = CGPoint(x: 180, y: 70)
        view.touchesMoved([m1, m2, m3], with: nil)
        view.touchesEnded([m1, m2, m3], with: nil)
        await store.sendQueueTail?.value

        let events = await transport.sentInputEvents
        #expect(events.contains(.pointerButton(button: .right, isDown: true, normalizedX: 0.5, normalizedY: 0.5)))
        #expect(events.contains(.pointerButton(button: .right, isDown: false, normalizedX: 0.5, normalizedY: 0.5)))
        #expect(events.contains { isLeftButton($0, isDown: true) })
        #expect(events.contains { isLeftButton($0, isDown: false) })
        #expect(events.contains { isActiveScroll($0, phase: .began) })
        #expect(events.contains { isActiveScroll($0, phase: .ended) })
        let expectedSwipe = TouchGestureCatalog.swipeAction(for: .three, direction: .up)
        #expect(expectedSwipe.map { events.contains(.systemAction($0)) } == true)
    }

    @Test("Switching Trackpad mode cancels active drag and scroll [control:fullscreen-trackpad-mode-switch-cancel]")
    func modeSwitchCancelsActiveDragAndScrollCleanly() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let directDrag = SyntheticDirectTouch(location: CGPoint(x: 40, y: 90))
        view.touchesBegan([directDrag], with: nil)
        directDrag.location = CGPoint(x: 120, y: 90)
        view.touchesMoved([directDrag], with: nil)
        await store.sendQueueTail?.value
        #expect(store.pictureTouchEngine.isDragging)

        store.setFullScreenTrackpadMode(true)
        view.isRelativeTrackpadModeActive = true
        await store.sendQueueTail?.value
        #expect(store.pictureTouchEngine.isDragging == false)
        #expect(store.cursorState.isDragging == false)
        let afterDirectCancel = await transport.sentInputEvents
        #expect(afterDirectCancel.last.map { isLeftButton($0, isDown: false) } == true)

        directDrag.location = CGPoint(x: 200, y: 90)
        view.touchesMoved([directDrag], with: nil)
        view.touchesEnded([directDrag], with: nil)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.count == afterDirectCancel.count)

        let s1 = SyntheticDirectTouch(location: CGPoint(x: 120, y: 90))
        let s2 = SyntheticDirectTouch(location: CGPoint(x: 160, y: 90))
        view.touchesBegan([s1, s2], with: nil)
        s1.location = CGPoint(x: 120, y: 120)
        s2.location = CGPoint(x: 160, y: 120)
        view.touchesMoved([s1, s2], with: nil)
        await store.sendQueueTail?.value
        #expect(store.trackpadEngine.mode == .twoFingerScroll)

        store.setFullScreenTrackpadMode(false)
        view.isRelativeTrackpadModeActive = false
        await store.sendQueueTail?.value
        #expect(store.trackpadEngine.mode == .idle)
        #expect(store.scrollMomentumCoast == nil)
        let afterScrollCancel = await transport.sentInputEvents
        #expect(afterScrollCancel.last == .scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled)))

        s1.location = CGPoint(x: 120, y: 150)
        s2.location = CGPoint(x: 160, y: 150)
        view.touchesMoved([s1, s2], with: nil)
        view.touchesEnded([s1, s2], with: nil)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.count == afterScrollCancel.count)
    }

    @Test("Turning Trackpad mode off during an active relative drag releases left button")
    func turningTrackpadModeOffDuringActiveRelativeDragReleasesLeftButton() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.setFullScreenTrackpadMode(true)
        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: true)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let anchor = SyntheticDirectTouch(location: CGPoint(x: 80, y: 90))
        view.touchesBegan([anchor], with: nil)
        view.evaluateRelativeHoldTimer(at: CACurrentMediaTime() + TrackpadGestureEngine.holdCueDurationSeconds + 0.1)
        let mover = SyntheticDirectTouch(location: CGPoint(x: 120, y: 90))
        view.touchesBegan([mover], with: nil)
        mover.location = CGPoint(x: 160, y: 90)
        view.touchesMoved([mover], with: nil)
        await store.sendQueueTail?.value
        #expect(store.trackpadEngine.isDragging)

        store.setFullScreenTrackpadMode(false)
        view.isRelativeTrackpadModeActive = false
        await store.sendQueueTail?.value
        #expect(store.trackpadEngine.isDragging == false)
        #expect(store.cursorState.isDragging == false)
        let afterCancel = await transport.sentInputEvents
        #expect(afterCancel.last.map { isLeftButton($0, isDown: false) } == true)

        mover.location = CGPoint(x: 220, y: 90)
        view.touchesMoved([mover], with: nil)
        view.touchesEnded([mover, anchor], with: nil)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.count == afterCancel.count)
    }

    @Test("View-only and forced view-only Sessions emit zero events [control:fullscreen-trackpad-view-only]")
    func viewOnlySessionsEmitZeroEventsInFullScreenTrackpadMode() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.setFullScreenTrackpadMode(true)

        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: true)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        store.connectionState = .connected(
            hostName: "Full-Screen Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: false
        )
        await store.releaseHeldInputsForHostViewOnly()

        let swipe = SyntheticDirectTouch(location: CGPoint(x: 80, y: 90))
        view.touchesBegan([swipe], with: nil)
        swipe.location = CGPoint(x: 150, y: 90)
        view.touchesMoved([swipe], with: nil)
        view.touchesEnded([swipe], with: nil)

        let tap = SyntheticDirectTouch(location: CGPoint(x: 100, y: 90))
        view.touchesBegan([tap], with: nil)
        view.touchesEnded([tap], with: nil)

        store.connectionState = .connected(
            hostName: "Full-Screen Mac",
            displays: [DisplayDescriptor(id: 1, name: "Built-in", width: 1600, height: 900, scaleFactor: 2)],
            hostInputEnabled: true
        )
        store.activeHostAccessLevel = .readOnlyDueToTierLimit

        let readOnlySwipe = SyntheticDirectTouch(location: CGPoint(x: 80, y: 90))
        view.touchesBegan([readOnlySwipe], with: nil)
        readOnlySwipe.location = CGPoint(x: 160, y: 90)
        view.touchesMoved([readOnlySwipe], with: nil)
        view.touchesEnded([readOnlySwipe], with: nil)
        await store.sendQueueTail?.value

        #expect(await transport.sentInputEvents.isEmpty)
    }

    @Test("Indirect pointer, local pinch, and deck exit stay intact [control:fullscreen-trackpad-indirect-and-exit]")
    func indirectPointerPinchAndDeckExitStayIntact() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }
        store.setFullScreenTrackpadMode(true)

        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: true)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let f1 = SyntheticDirectTouch(location: CGPoint(x: 120, y: 90))
        let f2 = SyntheticDirectTouch(location: CGPoint(x: 200, y: 90))
        view.touchesBegan([f1, f2], with: nil)
        view.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        view.handlePinch(state: .changed, scale: 2.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        view.handlePinch(state: .ended, scale: 2.0, location: CGPoint(x: 160, y: 90), touchCount: 2)
        view.touchesEnded([f1, f2], with: nil)
        await store.sendQueueTail?.value
        #expect(abs(store.cursorState.zoomScale - 2.0) < 0.001)
        #expect(await transport.sentInputEvents.isEmpty)

        store.setZoomScale(1.0)
        let mouseTouch = SyntheticIndirectTouch(location: CGPoint(x: 160, y: 90))
        view.touchesBegan([mouseTouch], with: nil)
        view.touchesEnded([mouseTouch], with: nil)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.contains(
            .pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5)
        ))

        view.isRelativeTrackpadModeActive = false
        let splitTap = SyntheticDirectTouch(location: CGPoint(x: 240, y: 135))
        view.touchesBegan([splitTap], with: nil)
        view.touchesEnded([splitTap], with: nil)
        await store.sendQueueTail?.value
        #expect(await transport.sentInputEvents.last == .pointerButton(
            button: .left,
            isDown: false,
            normalizedX: 0.75,
            normalizedY: 0.75
        ))

        await store.disconnect(reason: "done")
        #expect(store.isFullScreenTrackpadMode == false)
    }

    @Test(
        "Mac picture and full-screen trackpad pinch stay blocked during swipes and drags, and editing gestures stay off [control:fullscreen-pinch-yields-to-swipes]"
    )
    func fullScreenAndDirectPinchYieldToSwipesAndDragsAndDisableEditingGestures() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let keyboardView = PhysicalKeyboardResponderView(store: store)
        #expect(keyboardView.editingInteractionConfiguration == .none)

        for relativeMode in [false, true] {
            store.setZoomScale(1.0)
            store.setFullScreenTrackpadMode(relativeMode)
            let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: relativeMode)
            view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
            #expect(view.editingInteractionConfiguration == .none)

            let f1 = SyntheticDirectTouch(location: CGPoint(x: 80, y: 140))
            let f2 = SyntheticDirectTouch(location: CGPoint(x: 130, y: 140))
            let f3 = SyntheticDirectTouch(location: CGPoint(x: 180, y: 140))
            view.touchesBegan([f1, f2, f3], with: nil)
            #expect(view.gestureRecognizerShouldBegin(view.pinchGestureRecognizer) == false)
            view.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 130, y: 140), touchCount: 3)
            view.handlePinch(state: .changed, scale: 1.8, location: CGPoint(x: 130, y: 140), touchCount: 3)
            f1.location = CGPoint(x: 80, y: 76)
            f2.location = CGPoint(x: 130, y: 76)
            f3.location = CGPoint(x: 180, y: 76)
            view.touchesMoved([f1, f2, f3], with: nil)
            view.touchesEnded([f1, f2, f3], with: nil)
            #expect(abs(store.cursorState.zoomScale - 1.0) < 0.001)

            let q1 = SyntheticDirectTouch(location: CGPoint(x: 100, y: 90))
            let q2 = SyntheticDirectTouch(location: CGPoint(x: 135, y: 90))
            let q3 = SyntheticDirectTouch(location: CGPoint(x: 170, y: 90))
            let q4 = SyntheticDirectTouch(location: CGPoint(x: 205, y: 90))
            view.touchesBegan([q1, q2, q3, q4], with: nil)
            #expect(view.gestureRecognizerShouldBegin(view.pinchGestureRecognizer) == false)
            view.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 150, y: 90), touchCount: 4)
            view.handlePinch(state: .changed, scale: 1.8, location: CGPoint(x: 150, y: 90), touchCount: 4)
            q1.location = CGPoint(x: 36, y: 90)
            q2.location = CGPoint(x: 71, y: 90)
            q3.location = CGPoint(x: 106, y: 90)
            q4.location = CGPoint(x: 141, y: 90)
            view.touchesMoved([q1, q2, q3, q4], with: nil)
            view.touchesEnded([q1, q2, q3, q4], with: nil)
            #expect(abs(store.cursorState.zoomScale - 1.0) < 0.001)
        }
        await store.sendQueueTail?.value

        let sent = await transport.sentInputEvents
        #expect(sent.filter { $0 == .systemAction(.missionControl) }.count == 2)
        #expect(sent.filter { $0 == .systemAction(.spaceRight) }.count == 2)
    }

    private func isLeftButton(_ event: InputEvent, isDown: Bool) -> Bool {
        if case .pointerButton(.left, isDown, _, _) = event {
            return true
        }
        return false
    }

    private func isActiveScroll(_ event: InputEvent, phase: ScrollPhase) -> Bool {
        if case .scroll(_, _, true, .active(phase)) = event {
            return true
        }
        return false
    }

    private func makeConnectedStore() async throws -> (WorkspaceStore, GatedOrderTransport) {
        let transport = GatedOrderTransport(pauseFirstInput: false)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let hostKey = NoisePrivateKey().publicKey
        let record = PairedHostRecord(
            hostName: "Full-Screen Mac",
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

private final class SyntheticIndirectTouch: UITouch {
    var location: CGPoint

    init(location: CGPoint) {
        self.location = location
        super.init()
    }

    override var type: UITouch.TouchType {
        .indirectPointer
    }

    override func location(in _: UIView?) -> CGPoint {
        location
    }
}
