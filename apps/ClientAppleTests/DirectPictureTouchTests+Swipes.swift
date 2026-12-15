import CoreGraphics
import CoreProtocol
import Foundation
import Testing
import UIKit
@testable import VetroClient

extension DirectPictureTouchTests {
    @Test("Mac picture supports three- and four-finger swipes [control:picture-touch-swipes]")
    func directPictureSupportsThreeAndFourFingerSwipesAndStaggeredScroll() async throws {
        let (store, transport) = try await makeConnectedStore()
        defer { Task { await store.disconnect(reason: "test complete") } }

        let captureView = IndirectPointerCaptureUIView(store: store, isRelativeTrackpadModeActive: false)
        captureView.frame = CGRect(x: 0, y: 0, width: 320, height: 180)

        let m1 = SyntheticDirectTouch(location: CGPoint(x: 100, y: 140))
        let m2 = SyntheticDirectTouch(location: CGPoint(x: 140, y: 140))
        let m3 = SyntheticDirectTouch(location: CGPoint(x: 180, y: 140))
        captureView.touchesBegan([m1, m2, m3], with: nil)
        m1.location = CGPoint(x: 100, y: 76)
        m2.location = CGPoint(x: 140, y: 76)
        m3.location = CGPoint(x: 180, y: 76)
        captureView.touchesMoved([m1, m2, m3], with: nil)
        captureView.touchesEnded([m1, m2, m3], with: nil)

        let f1 = SyntheticDirectTouch(location: CGPoint(x: 100, y: 90))
        let f2 = SyntheticDirectTouch(location: CGPoint(x: 135, y: 90))
        let f3 = SyntheticDirectTouch(location: CGPoint(x: 170, y: 90))
        let f4 = SyntheticDirectTouch(location: CGPoint(x: 205, y: 90))
        captureView.touchesBegan([f1, f2, f3, f4], with: nil)
        f1.location = CGPoint(x: 36, y: 90)
        f2.location = CGPoint(x: 71, y: 90)
        f3.location = CGPoint(x: 106, y: 90)
        f4.location = CGPoint(x: 141, y: 90)
        captureView.touchesMoved([f1, f2, f3, f4], with: nil)
        captureView.touchesEnded([f1, f2, f3, f4], with: nil)

        let s1 = SyntheticDirectTouch(location: CGPoint(x: 120, y: 50))
        let s2 = SyntheticDirectTouch(location: CGPoint(x: 160, y: 50))
        captureView.touchesBegan([s1, s2], with: nil)
        s1.location = CGPoint(x: 120, y: 70)
        s2.location = CGPoint(x: 160, y: 70)
        captureView.touchesMoved([s1, s2], with: nil)
        #expect(store.pictureTouchEngine.mode == .twoFingerScroll)
        let s3 = SyntheticDirectTouch(location: CGPoint(x: 200, y: 70))
        captureView.touchesBegan([s3], with: nil)
        s1.location = CGPoint(x: 120, y: 134)
        s2.location = CGPoint(x: 160, y: 134)
        s3.location = CGPoint(x: 200, y: 134)
        captureView.touchesMoved([s1, s2, s3], with: nil)
        captureView.touchesEnded([s1, s2, s3], with: nil)
        await store.sendQueueTail?.value

        let events = await transport.sentInputEvents
        #expect(events.contains(.systemAction(.missionControl)))
        #expect(events.contains(.systemAction(.spaceRight)))
        #expect(events.contains(.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled))))
        #expect(events.contains(.systemAction(.appExpose)))
    }

    @Test("Mac picture promotes early drag to swipe and releases left button")
    func directPictureEarlyDragPromotesToSwipe() {
        var engine = DirectPictureTouchEngine()
        var cursor = PredictedCursorState()
        let viewport = CGSize(width: 320, height: 180)
        let video = CGSize(width: 1600, height: 900)
        _ = engine.touchesBegan(
            [TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 140))],
            at: 10.0,
            containerSize: viewport,
            cursor: &cursor
        )
        _ = engine.touchesMoved(
            [TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 125))],
            at: 10.02,
            containerSize: viewport,
            videoSize: video,
            cursor: &cursor
        )
        #expect(engine.isDragging)
        let promoteEarly = engine.touchesBegan(
            [
                TrackpadTouchSample(id: 2, location: CGPoint(x: 140, y: 125)),
                TrackpadTouchSample(id: 3, location: CGPoint(x: 180, y: 125))
            ],
            at: 10.05,
            containerSize: viewport,
            cursor: &cursor
        )
        #expect(engine.isDragging == false)
        #expect(promoteEarly.events.contains {
            if case .pointerButton(.left, false, _, _) = $0 { return true }
            return false
        })
        let earlySwipe = engine.touchesMoved(
            [
                TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 61)),
                TrackpadTouchSample(id: 2, location: CGPoint(x: 140, y: 61)),
                TrackpadTouchSample(id: 3, location: CGPoint(x: 180, y: 61))
            ],
            at: 10.10,
            containerSize: viewport,
            videoSize: video,
            cursor: &cursor
        )
        #expect(earlySwipe.events == [.systemAction(.missionControl)])
    }

    @Test("Mac picture keeps long drags intact when extra fingers touch down")
    func directPictureLongDragStaysIntact() {
        var engine = DirectPictureTouchEngine()
        var cursor = PredictedCursorState()
        let viewport = CGSize(width: 320, height: 180)
        let video = CGSize(width: 1600, height: 900)
        _ = engine.touchesBegan(
            [TrackpadTouchSample(id: 21, location: CGPoint(x: 100, y: 140))],
            at: 20.0,
            containerSize: viewport,
            cursor: &cursor
        )
        _ = engine.touchesMoved(
            [TrackpadTouchSample(id: 21, location: CGPoint(x: 100, y: 120))],
            at: 20.02,
            containerSize: viewport,
            videoSize: video,
            cursor: &cursor
        )
        #expect(engine.isDragging)
        let lateExtras = engine.touchesBegan(
            [
                TrackpadTouchSample(id: 22, location: CGPoint(x: 140, y: 120)),
                TrackpadTouchSample(id: 23, location: CGPoint(x: 180, y: 120))
            ],
            at: 20.30,
            containerSize: viewport,
            cursor: &cursor
        )
        #expect(engine.isDragging)
        #expect(lateExtras.events.isEmpty)
    }
}
