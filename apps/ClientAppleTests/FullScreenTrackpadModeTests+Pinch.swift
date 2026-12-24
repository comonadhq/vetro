import CoreGraphics
import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

extension FullScreenTrackpadModeTests {
    @Test(
        "Picture and full-screen pinch yield to swipes [control:fullscreen-pinch-yields-to-swipes]"
    )
    func fullScreenAndDirectPinchYieldToSwipesAndDragsAndDisableEditingGestures() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let keyboardView = PhysicalKeyboardResponderView(store: store)
        #expect(keyboardView.editingInteractionConfiguration == .none)

        for relativeMode in [false, true] {
            store.setZoomScale(1.0)
            store.applyScreenSetup(relativeMode ? .pointerFull : .touchFull)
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

    @Test("Picture and full-screen pinch cancel and promote to swipe on third finger")
    func pictureAndFullScreenPinchPromoteToSwipeWhenThirdFingerLands() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        for relativeMode in [false, true] {
            store.setZoomScale(1.0)
            store.applyScreenSetup(relativeMode ? .pointerFull : .touchFull)
            let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: relativeMode)
            view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

            let f1 = SyntheticDirectTouch(location: CGPoint(x: 80, y: 140))
            let f2 = SyntheticDirectTouch(location: CGPoint(x: 130, y: 140))
            view.touchesBegan([f1, f2], with: nil)
            view.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 105, y: 140), touchCount: 2)
            view.handlePinch(state: .changed, scale: 1.15, location: CGPoint(x: 105, y: 140), touchCount: 2)
            let f3 = SyntheticDirectTouch(location: CGPoint(x: 180, y: 140))
            view.touchesBegan([f3], with: nil)
            #expect(view.pinchPhase == .idle)
            #expect(abs(store.cursorState.zoomScale - 1.0) < 0.001)
            f1.location = CGPoint(x: 80, y: 72)
            f2.location = CGPoint(x: 130, y: 72)
            f3.location = CGPoint(x: 180, y: 72)
            view.touchesMoved([f1, f2, f3], with: nil)
            view.touchesEnded([f1, f2, f3], with: nil)

            let g1 = SyntheticDirectTouch(location: CGPoint(x: 80, y: 50))
            let g2 = SyntheticDirectTouch(location: CGPoint(x: 130, y: 50))
            view.touchesBegan([g1, g2], with: nil)
            view.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 105, y: 50), touchCount: 2)
            view.handlePinch(state: .changed, scale: 1.2, location: CGPoint(x: 105, y: 50), touchCount: 3)
            let g3 = SyntheticDirectTouch(location: CGPoint(x: 180, y: 50))
            view.touchesBegan([g3], with: nil)
            #expect(view.pinchPhase == .idle)
            g1.location = CGPoint(x: 80, y: 120)
            g2.location = CGPoint(x: 130, y: 120)
            g3.location = CGPoint(x: 180, y: 120)
            view.touchesMoved([g1, g2, g3], with: nil)
            view.touchesEnded([g1, g2, g3], with: nil)
        }
        await store.sendQueueTail?.value

        let sent = await transport.sentInputEvents
        #expect(sent.filter { $0 == .systemAction(.missionControl) }.count == 2)
        #expect(sent.filter { $0 == .systemAction(.appExpose) }.count == 2)
    }

    @Test("Split Trackpad releases early drag before swipe on third finger")
    func splitTrackpadReleasesEarlyDragBeforeSwipe() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let trackpadView = TrackpadControlUIView(store: store)
        trackpadView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let t1 = SyntheticDirectTouch(location: CGPoint(x: 80, y: 140))
        trackpadView.touchesBegan([t1], with: nil)
        _ = store.trackpadEngine.evaluateHoldTimer(
            at: CACurrentMediaTime() + TrackpadGestureEngine.holdCueDurationSeconds + 0.05,
            cursor: &store.cursorState
        )
        let t2 = SyntheticDirectTouch(location: CGPoint(x: 130, y: 140))
        trackpadView.touchesBegan([t2], with: nil)
        t2.location = CGPoint(x: 138, y: 140)
        trackpadView.touchesMoved([t2], with: nil)
        #expect(store.trackpadEngine.isDragging)
        let t3 = SyntheticDirectTouch(location: CGPoint(x: 180, y: 140))
        trackpadView.touchesBegan([t3], with: nil)
        t1.location = CGPoint(x: 80, y: 72)
        t2.location = CGPoint(x: 138, y: 72)
        t3.location = CGPoint(x: 180, y: 72)
        trackpadView.touchesMoved([t1, t2, t3], with: nil)
        trackpadView.touchesEnded([t1, t2, t3], with: nil)
        await store.sendQueueTail?.value

        let events = await transport.sentInputEvents
        let upIndex = events.firstIndex {
            if case .pointerButton(.left, false, _, _) = $0 { return true }
            return false
        }
        let swipeIndex = events.firstIndex(of: .systemAction(.missionControl))
        #expect(upIndex != nil)
        #expect(swipeIndex != nil)
        if let upIndex, let swipeIndex {
            #expect(upIndex < swipeIndex)
        }
    }

    @Test("Full-screen Trackpad releases early drag before swipe on third finger")
    func fullScreenTrackpadReleasesEarlyDragBeforeSwipe() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        store.applyScreenSetup(.pointerFull)
        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: true)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let f1 = SyntheticDirectTouch(location: CGPoint(x: 80, y: 140))
        view.touchesBegan([f1], with: nil)
        view.evaluateRelativeHoldTimer(
            at: CACurrentMediaTime() + TrackpadGestureEngine.holdCueDurationSeconds + 0.05
        )
        let f2 = SyntheticDirectTouch(location: CGPoint(x: 130, y: 140))
        view.touchesBegan([f2], with: nil)
        f2.location = CGPoint(x: 138, y: 140)
        view.touchesMoved([f2], with: nil)
        #expect(store.trackpadEngine.isDragging)
        let f3 = SyntheticDirectTouch(location: CGPoint(x: 180, y: 140))
        view.touchesBegan([f3], with: nil)
        f1.location = CGPoint(x: 80, y: 72)
        f2.location = CGPoint(x: 138, y: 72)
        f3.location = CGPoint(x: 180, y: 72)
        view.touchesMoved([f1, f2, f3], with: nil)
        view.touchesEnded([f1, f2, f3], with: nil)
        await store.sendQueueTail?.value

        let events = await transport.sentInputEvents
        let upIndex = events.firstIndex {
            if case .pointerButton(.left, false, _, _) = $0 { return true }
            return false
        }
        let swipeIndex = events.firstIndex(of: .systemAction(.missionControl))
        #expect(upIndex != nil)
        #expect(swipeIndex != nil)
        if let upIndex, let swipeIndex {
            #expect(upIndex < swipeIndex)
        }
    }

    @Test("Zoomed picture pinch pan restores scale and viewport offset on swipe promotion")
    func zoomedPicturePinchPanRestoresScaleAndViewportOffsetOnSwipePromotion() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        store.setZoomScale(2.0, centeredAt: CGPoint(x: 0.4, y: 0.4))
        let initialScale = store.cursorState.zoomScale
        let initialOffset = store.cursorState.viewportOffset

        let view = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
        view.frame = CGRect(x: 0, y: 0, width: 320, height: 180)
        let f1 = SyntheticDirectTouch(location: CGPoint(x: 110, y: 120))
        let f2 = SyntheticDirectTouch(location: CGPoint(x: 170, y: 120))
        view.touchesBegan([f1, f2], with: nil)
        view.handlePinch(state: .began, scale: 1.0, location: CGPoint(x: 140, y: 120), touchCount: 2)
        view.handlePinch(state: .changed, scale: 1.0, location: CGPoint(x: 60, y: 60), touchCount: 2)
        #expect(store.cursorState.viewportOffset != initialOffset)

        let f3 = SyntheticDirectTouch(location: CGPoint(x: 230, y: 120))
        view.touchesBegan([f3], with: nil)
        #expect(view.pinchPhase == .idle)
        #expect(abs(store.cursorState.zoomScale - initialScale) < 0.0001)
        #expect(abs(store.cursorState.viewportOffset.x - initialOffset.x) < 0.0001)
        #expect(abs(store.cursorState.viewportOffset.y - initialOffset.y) < 0.0001)

        f1.location = CGPoint(x: 110, y: 52)
        f2.location = CGPoint(x: 170, y: 52)
        f3.location = CGPoint(x: 230, y: 52)
        view.touchesMoved([f1, f2, f3], with: nil)
        view.touchesEnded([f1, f2, f3], with: nil)
        await store.sendQueueTail?.value

        #expect(await transport.sentInputEvents.contains(.systemAction(.missionControl)))
    }
}
