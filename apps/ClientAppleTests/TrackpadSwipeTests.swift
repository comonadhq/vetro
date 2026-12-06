import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Trackpad Three- and Four-Finger Swipes")
struct TrackpadSwipeTests {
    @Test("Pending swipe restarts from the new centroid on finger change [control:swipe-restarts-on-finger-change]")
    func pendingSwipeRestartsOnFingerChange() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState()
        let surface = CGSize(width: 400, height: 400)

        let threeAtStart = [
            TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 2, location: CGPoint(x: 140, y: 100)),
            TrackpadTouchSample(id: 3, location: CGPoint(x: 180, y: 100))
        ]
        let fourthFarAway = TrackpadTouchSample(id: 4, location: CGPoint(x: 140, y: 300))

        _ = engine.touchesBegan(threeAtStart, at: 1.0, surfaceSize: surface, cursor: &cursor)
        _ = engine.touchesBegan([fourthFarAway], at: 1.02, surfaceSize: surface, cursor: &cursor)

        let fourMovedOnePoint = [
            TrackpadTouchSample(id: 1, location: CGPoint(x: 100, y: 101)),
            TrackpadTouchSample(id: 2, location: CGPoint(x: 140, y: 101)),
            TrackpadTouchSample(id: 3, location: CGPoint(x: 180, y: 101)),
            TrackpadTouchSample(id: 4, location: CGPoint(x: 140, y: 301))
        ]
        let afterFourthLanding = engine.touchesMoved(fourMovedOnePoint, at: 1.04, surfaceSize: surface, cursor: &cursor)
        #expect(afterFourthLanding.events.isEmpty)
        #expect(afterFourthLanding.haptic == nil)

        _ = engine.touchesEnded(fourMovedOnePoint, at: 1.08, surfaceSize: surface, cursor: &cursor)

        let fourAtStart = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 140, y: 100)),
            TrackpadTouchSample(id: 13, location: CGPoint(x: 180, y: 100)),
            TrackpadTouchSample(id: 14, location: CGPoint(x: 140, y: 300))
        ]
        _ = engine.touchesBegan(fourAtStart, at: 2.0, surfaceSize: surface, cursor: &cursor)
        _ = engine.touchesEnded([fourAtStart[3]], at: 2.02, surfaceSize: surface, cursor: &cursor)

        let threeMovedOnePoint = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 100, y: 99)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 140, y: 99)),
            TrackpadTouchSample(id: 13, location: CGPoint(x: 180, y: 99))
        ]
        let afterFourthLift = engine.touchesMoved(threeMovedOnePoint, at: 2.04, surfaceSize: surface, cursor: &cursor)
        #expect(afterFourthLift.events.isEmpty)
        #expect(afterFourthLift.haptic == nil)

        let threeMovedSixtyFour = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 100, y: 36)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 140, y: 36)),
            TrackpadTouchSample(id: 13, location: CGPoint(x: 180, y: 36))
        ]
        let committed = engine.touchesMoved(threeMovedSixtyFour, at: 2.08, surfaceSize: surface, cursor: &cursor)
        #expect(committed.events == [.systemAction(.missionControl)])
        #expect(committed.haptic == nil)

        let followUpMove = [
            TrackpadTouchSample(id: 11, location: CGPoint(x: 100, y: 0)),
            TrackpadTouchSample(id: 12, location: CGPoint(x: 140, y: 0)),
            TrackpadTouchSample(id: 13, location: CGPoint(x: 180, y: 0))
        ]
        let afterCommit = engine.touchesMoved(followUpMove, at: 2.12, surfaceSize: surface, cursor: &cursor)
        #expect(afterCommit.events.isEmpty)
        #expect(afterCommit.haptic == nil)
    }
}
