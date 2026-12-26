import CoreGraphics
import CoreProtocol
import Foundation
@testable import VetroClient

struct ContentTouchLab {
    static let size = CGSize(width: 400, height: 225)
    static let video = CGSize(width: 1600, height: 900)

    var size = Self.size
    var engine = DirectPictureTouchEngine()
    var cursor = PredictedCursorState()
    var events: [InputEvent] = []
    var last = TrackpadGestureOutput.empty
    var newClicks = 0
    var isLeftFree = true

    var start = TouchStart(
        videoSize: Self.video,
        number: 2,
        waitLimit: 0.05,
        steps: ScrollSteps(macPointsPerFingerPoint: 4)
    )

    mutating func down(_ point: CGPoint, id: Int = 1, at time: TimeInterval = 10) {
        take(engine.touchesBegan(
            [TrackpadTouchSample(id: id, location: point)],
            at: time,
            containerSize: size,
            start: start,
            isLeftFree: isLeftFree,
            cursor: &cursor
        ))
    }

    mutating func move(_ point: CGPoint, id: Int = 1, at time: TimeInterval) {
        take(engine.touchesMoved(
            [TrackpadTouchSample(id: id, location: point)],
            at: time,
            containerSize: size,
            videoSize: Self.video,
            isLeftFree: isLeftFree,
            cursor: &cursor
        ))
    }

    mutating func up(_ point: CGPoint, id: Int = 1, at time: TimeInterval) {
        take(engine.touchesEnded(
            [TrackpadTouchSample(id: id, location: point)],
            at: time,
            containerSize: size,
            videoSize: Self.video,
            cursor: &cursor,
            isLeftFree: isLeftFree
        ))
    }

    mutating func answer(_ kind: PointKind, number: UInt32 = 2, at time: TimeInterval) {
        take(engine.answer(kind, number: number, at: time, isLeftFree: isLeftFree, cursor: &cursor))
    }

    mutating func wait(until time: TimeInterval) {
        take(engine.advance(to: time, isLeftFree: isLeftFree, cursor: &cursor))
    }

    mutating func cancel() {
        take(engine.cancelActiveTouches(cursor: &cursor, emitScrollCancel: true))
    }

    mutating func takeEvents() -> [InputEvent] {
        defer { events = [] }
        return events
    }

    private mutating func take(_ output: TrackpadGestureOutput) {
        last = output
        events += output.events
        newClicks += output.startsNewClick ? 1 : 0
    }
}

extension InputEvent {
    static func move(_ x: CGFloat, _ y: CGFloat) -> Self {
        .pointerMove(normalizedX: share(x, of: 400), normalizedY: share(y, of: 225))
    }

    static func left(_ isDown: Bool, _ x: CGFloat, _ y: CGFloat) -> Self {
        .pointerButton(button: .left, isDown: isDown, normalizedX: share(x, of: 400), normalizedY: share(y, of: 225))
    }

    static func right(_ isDown: Bool, _ x: CGFloat, _ y: CGFloat) -> Self {
        .pointerButton(button: .right, isDown: isDown, normalizedX: share(x, of: 400), normalizedY: share(y, of: 225))
    }

    static func scroll(_ x: Float, _ y: Float, _ phase: ScrollPhase) -> Self {
        .scroll(deltaX: x, deltaY: y, isPrecise: true, phase: .active(phase))
    }

    private static func share(_ value: CGFloat, of length: CGFloat) -> Float {
        Float(value / length)
    }
}
