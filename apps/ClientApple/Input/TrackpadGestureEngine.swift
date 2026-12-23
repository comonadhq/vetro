import CoreGraphics
import CoreProtocol
import Foundation

struct TrackpadTouchSample: Equatable, Sendable {
    let id: Int
    let location: CGPoint
}

enum TrackpadHapticCue: Equatable, Sendable {
    case dragCueArmed
    case dragEnded
}

enum SwipeFingers: Equatable, Sendable {
    case three
    case four

    init?(touchCount: Int) {
        switch touchCount {
        case 3:
            self = .three
        case 4:
            self = .four
        default:
            return nil
        }
    }
}

enum SwipeOutcome: Equatable, Sendable {
    case none
    case action(SystemAction)
}

struct TrackpadGestureOutput: Equatable, Sendable {
    let events: [InputEvent]
    let haptic: TrackpadHapticCue?
    let momentumCoast: ScrollMomentumCoast?

    init(
        events: [InputEvent],
        haptic: TrackpadHapticCue?,
        momentumCoast: ScrollMomentumCoast? = nil
    ) {
        self.events = events
        self.haptic = haptic
        self.momentumCoast = momentumCoast
    }

    static let empty = Self(events: [], haptic: nil)
}

struct TrackpadGestureEngine: Equatable, Sendable {
    static let holdCueDurationSeconds: TimeInterval = 0.32
    static let singleTapMaxDurationSeconds: TimeInterval = 0.25
    static let twoFingerTapMaxDurationSeconds: TimeInterval = 0.30
    static let tapMaxDriftPoints: CGFloat = 10.0
    static let twoFingerTapMaxDriftPoints: CGFloat = 12.0
    static let pinchSpreadSuppressionPoints: CGFloat = 16.0
    static let earlyDragSwipePromotionWindowSeconds: TimeInterval = 0.18
    static let swipeThresholdPoints: CGFloat = 48.0

    struct HoldCueState: Equatable {
        let anchorTouchID: Int
        let anchorStart: CGPoint
        let dragTouchID: Int?
    }

    struct TwoFingerCandidateState: Equatable {
        let startPoints: [Int: CGPoint]
        let startCentroid: CGPoint
        let startSpread: CGFloat
        let startTime: TimeInterval
        let tapDisqualified: Bool
    }

    enum Mode: Equatable {
        case idle
        case singleFingerCandidate(touchID: Int, startPoint: CGPoint, startTime: TimeInterval)
        case singleFingerMove
        case holdCueArmed(HoldCueState)
        case dragging(anchorTouchID: Int, dragTouchID: Int, startedAt: TimeInterval)
        case twoFingerCandidate(TwoFingerCandidateState)
        case twoFingerScroll
        case swipePending(fingerCount: Int, startCentroid: CGPoint)
        case swipeCommitted
    }

    var activeTouches: [Int: CGPoint] = [:]
    var mode: Mode = .idle
    var scrollVelocityTracker = ScrollVelocityTracker()
    private var lastTouchTime: TimeInterval?

    var isDragging: Bool {
        if case .dragging = mode {
            return true
        }
        return false
    }

    var isHoldCueArmed: Bool {
        if case .holdCueArmed = mode {
            return true
        }
        return false
    }

    var blocksPinch: Bool {
        switch mode {
        case .holdCueArmed, .dragging, .swipePending, .swipeCommitted:
            true
        case .idle, .singleFingerCandidate, .singleFingerMove, .twoFingerCandidate, .twoFingerScroll:
            false
        }
    }

    mutating func touchesBegan(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        for sample in samples {
            activeTouches[sample.id] = sample.location
        }
        lastTouchTime = timestamp
        let output = updateModeOnTouchDown(samples: samples, at: timestamp, cursor: &cursor)
        cursor.isHoldCueActive = isHoldCueArmed
        cursor.isDragging = isDragging
        return output
    }

    mutating func evaluateHoldTimer(
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard case let .singleFingerCandidate(touchID, startPoint, startTime) = mode,
              activeTouches.count == 1,
              let current = activeTouches[touchID],
              timestamp - startTime >= Self.holdCueDurationSeconds,
              Self.distance(from: startPoint, to: current) <= Self.tapMaxDriftPoints
        else {
            return .empty
        }
        mode = .holdCueArmed(HoldCueState(anchorTouchID: touchID, anchorStart: current, dragTouchID: nil))
        cursor.isHoldCueActive = true
        cursor.isDragging = false
        return TrackpadGestureOutput(events: [], haptic: .dragCueArmed)
    }

    mutating func touchesMoved(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        surface: PointerSurface,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let previousTouches = activeTouches
        let previousCentroid = currentCentroid()
        defer { lastTouchTime = timestamp }
        for sample in samples {
            activeTouches[sample.id] = sample.location
        }
        return handleMoveForCurrentMode(
            MoveContext(
                samples: samples,
                timestamp: timestamp,
                previousTouches: previousTouches,
                previousCentroid: previousCentroid,
                elapsed: timestamp - (lastTouchTime ?? timestamp),
                surface: surface
            ),
            cursor: &cursor
        )
    }

    mutating func touchesEnded(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        for sample in samples {
            activeTouches.removeValue(forKey: sample.id)
        }
        return finishTouches(endedSamples: samples, at: timestamp, cursor: &cursor)
    }

    mutating func cancelActiveTouches(
        cursor: inout PredictedCursorState,
        emitScrollCancel: Bool = false
    ) -> TrackpadGestureOutput {
        let wasDragging = isDragging
        let wasScrolling = mode == .twoFingerScroll
        activeTouches.removeAll()
        mode = .idle
        scrollVelocityTracker.reset()
        cursor.resetCueAndDrag()
        var events: [InputEvent] = []
        if wasDragging {
            let pos = cursor.normalizedPosition
            events.append(
                .pointerButton(button: .left, isDown: false, normalizedX: Float(pos.x), normalizedY: Float(pos.y))
            )
        }
        if emitScrollCancel, wasScrolling {
            events.append(.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled)))
        }
        return TrackpadGestureOutput(events: events, haptic: wasDragging ? .dragEnded : nil)
    }

    func currentCentroid() -> CGPoint {
        guard !activeTouches.isEmpty else {
            return .zero
        }
        var sumX: CGFloat = 0
        var sumY: CGFloat = 0
        for point in activeTouches.values {
            sumX += point.x
            sumY += point.y
        }
        let divisor = CGFloat(activeTouches.count)
        return CGPoint(x: sumX / divisor, y: sumY / divisor)
    }

    func currentTwoFingerSpread() -> CGFloat {
        let points = Array(activeTouches.values)
        guard points.count >= 2 else {
            return 0
        }
        return Self.distance(from: points[0], to: points[1])
    }

    static func distance(from start: CGPoint, to end: CGPoint) -> CGFloat {
        hypot(end.x - start.x, end.y - start.y)
    }

    static func detectSwipe(fingers: SwipeFingers, from start: CGPoint, to end: CGPoint) -> SwipeOutcome {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let direction: SwipeDirection
        if abs(dx) >= abs(dy), abs(dx) >= swipeThresholdPoints {
            direction = dx < 0 ? .left : .right
        } else if abs(dy) > abs(dx), abs(dy) >= swipeThresholdPoints {
            direction = dy < 0 ? .up : .down
        } else {
            return .none
        }
        guard let action = TouchGestureCatalog.swipeAction(for: fingers, direction: direction) else {
            return .none
        }
        return .action(action)
    }
}
