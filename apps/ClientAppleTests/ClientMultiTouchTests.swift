import CoreGraphics
import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

@Suite("Client Multi-Touch Tap Cancellation")
struct ClientMultiTouchCancellationTests {
    @Test("Remaining finger drifting after first lifts cancels two-finger right-click candidate")
    func remainingFingerDriftCancelsTwoFingerRightClick() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 200)
        let tapPair = [
            TrackpadTouchSample(id: 120, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 121, location: CGPoint(x: 150, y: 100))
        ]
        _ = engine.touchesBegan(tapPair, at: 12.0, surfaceSize: surface, cursor: &cursor)
        _ = engine.touchesEnded(
            [TrackpadTouchSample(id: 121, location: CGPoint(x: 150, y: 100))],
            at: 12.05,
            surfaceSize: surface,
            cursor: &cursor
        )
        let driftMove = engine.touchesMoved(
            [TrackpadTouchSample(id: 120, location: CGPoint(x: 100, y: 145))],
            at: 12.10,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(driftMove.events.isEmpty)
        let driftEnd = engine.touchesEnded(
            [TrackpadTouchSample(id: 120, location: CGPoint(x: 100, y: 145))],
            at: 12.15,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(driftEnd.events.isEmpty)
    }

    @Test("One finger moving past drift limit and returning cancels two-finger right-click")
    func singleFingerOutAndBackCancelsTwoFingerRightClick() {
        var engine = TrackpadGestureEngine()
        var cursor = PredictedCursorState(normalizedPosition: CGPoint(x: 0.5, y: 0.5))
        let surface = CGSize(width: 400, height: 200)
        let startPair = [
            TrackpadTouchSample(id: 130, location: CGPoint(x: 100, y: 100)),
            TrackpadTouchSample(id: 131, location: CGPoint(x: 150, y: 100))
        ]
        _ = engine.touchesBegan(startPair, at: 13.0, surfaceSize: surface, cursor: &cursor)
        let driftedOut = engine.touchesMoved(
            [TrackpadTouchSample(id: 130, location: CGPoint(x: 100, y: 116))],
            at: 13.04,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(driftedOut.events.isEmpty)
        let movedBack = engine.touchesMoved(
            [TrackpadTouchSample(id: 130, location: CGPoint(x: 100, y: 100))],
            at: 13.08,
            surfaceSize: surface,
            cursor: &cursor
        )
        #expect(movedBack.events.isEmpty)
        let ended = engine.touchesEnded(startPair, at: 13.12, surfaceSize: surface, cursor: &cursor)
        #expect(ended.events.isEmpty)
    }
}
