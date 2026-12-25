import CoreGraphics
import CoreProtocol
import Foundation

struct TrackpadTouchSample: Equatable, Sendable {
    let id: Int
    let location: CGPoint
}

enum TrackpadHapticCue: Equatable, Sendable {
    case dragCueArmed
    case dragLocked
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
    let startsNewClick: Bool
    let question: KindQuestion?

    init(
        events: [InputEvent],
        haptic: TrackpadHapticCue? = nil,
        momentumCoast: ScrollMomentumCoast? = nil,
        startsNewClick: Bool = false,
        question: KindQuestion? = nil
    ) {
        self.events = events
        self.haptic = haptic
        self.momentumCoast = momentumCoast
        self.startsNewClick = startsNewClick
        self.question = question
    }

    func followed(by next: Self) -> Self {
        Self(
            events: events + next.events,
            haptic: next.haptic ?? haptic,
            momentumCoast: next.momentumCoast ?? momentumCoast,
            startsNewClick: startsNewClick || next.startsNewClick,
            question: next.question ?? question
        )
    }

    static let empty = Self(events: [], haptic: nil)
}

struct TrackpadGestureEngine: Equatable, Sendable {
    static let holdCueDurationSeconds: TimeInterval = 0.32
    static let dragLockDurationSeconds: TimeInterval = 0.70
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
        let startTime: TimeInterval
    }

    struct TwoFingerCandidateState: Equatable, Sendable {
        let startPoints: [Int: CGPoint]
        let startCentroid: CGPoint
        let startSpread: CGFloat
        let startTime: TimeInterval
        var tapDisqualified: Bool

        var withoutTap: Self {
            var next = self
            next.tapDisqualified = true
            return next
        }
    }

    var hasTwoStillFingers: Bool {
        if case .twoFingerCandidate = mode { activeTouches.count == 2 } else { false }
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
        case rested
    }

    var activeTouches: [Int: CGPoint] = [:]
    var mode: Mode = .idle
    var scrollVelocityTracker = ScrollVelocityTracker()
    private var lastTouchTimes: [Int: TimeInterval] = [:]
    var buttonHold = ButtonHold.none
    var isButtonTaken = false
    private var hasTypedDuringTouch = false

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

    var isKeyHoldingButton: Bool {
        buttonHold == .key
    }

    var isSpaceTheMouseButton: Bool {
        isKeyHoldingButton || (mode == .singleFingerMove && activeTouches.count == 1 && !hasTypedDuringTouch)
    }

    mutating func keyTyped() {
        hasTypedDuringTouch = !activeTouches.isEmpty
    }

    mutating func pressButton(cursor: inout PredictedCursorState) -> TrackpadGestureOutput {
        guard !isButtonTaken else {
            return .empty
        }
        let wasDown = buttonHold.isDown
        buttonHold = .key
        cursor.isDragging = true
        cursor.dragLock = buttonHold.cue
        return wasDown ? .empty : buttonOutput(isDown: true, cursor: cursor)
    }

    mutating func releaseButton(cursor: inout PredictedCursorState) -> TrackpadGestureOutput {
        guard isKeyHoldingButton else {
            return .empty
        }
        buttonHold = .none
        if case .singleFingerCandidate = mode {
            mode = .singleFingerMove
        }
        cursor.isDragging = isDragging
        return buttonOutput(isDown: false, cursor: cursor)
    }

    func buttonOutput(isDown: Bool, cursor: PredictedCursorState) -> TrackpadGestureOutput {
        let position = cursor.normalizedPosition
        return TrackpadGestureOutput(
            events: [.pointerButton(
                button: .left,
                isDown: isDown,
                normalizedX: Float(position.x),
                normalizedY: Float(position.y)
            )],
            haptic: nil
        )
    }

    var blocksPinch: Bool {
        switch mode {
        case .holdCueArmed, .dragging, .swipePending, .swipeCommitted:
            true
        case .idle, .singleFingerCandidate, .singleFingerMove, .twoFingerCandidate, .twoFingerScroll, .rested:
            buttonHold.isDown
        }
    }

    mutating func touchesBegan(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let samples = buttonHold.isDown ? Array(samples.prefix(activeTouches.isEmpty ? 1 : 0)) : samples
        guard !samples.isEmpty else {
            return .empty
        }
        cursor.pointerMover = .trackpad
        if activeTouches.isEmpty {
            hasTypedDuringTouch = false
        }
        for sample in samples {
            activeTouches[sample.id] = sample.location
            lastTouchTimes[sample.id] = timestamp
        }
        if activeTouches.count > 1, buttonHold == .lockReady {
            buttonHold = .none
        }
        let output = updateModeOnTouchDown(samples: samples, at: timestamp, cursor: &cursor)
        cursor.isHoldCueActive = isHoldCueArmed
        syncButton(to: &cursor)
        return output
    }

    mutating func evaluateHoldTimer(
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        if case let .holdCueArmed(cue) = mode {
            return lockDragAfterHold(cue, at: timestamp, cursor: &cursor)
        }
        guard case let .singleFingerCandidate(touchID, startPoint, startTime) = mode,
              activeTouches.count == 1,
              buttonHold == .none,
              let current = activeTouches[touchID],
              timestamp - startTime >= Self.holdCueDurationSeconds,
              Self.distance(from: startPoint, to: current) <= Self.tapMaxDriftPoints
        else {
            return .empty
        }
        mode = .holdCueArmed(HoldCueState(
            anchorTouchID: touchID,
            anchorStart: current,
            dragTouchID: nil,
            startTime: startTime
        ))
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
        let samples = samples.filter { activeTouches[$0.id] != nil }
        guard !samples.isEmpty else {
            return .empty
        }
        let press = pressLockedButton(before: samples, cursor: &cursor)
        let previousTouches = activeTouches
        let previousCentroid = currentCentroid()
        let previousTimes = lastTouchTimes
        for sample in samples {
            activeTouches[sample.id] = sample.location
            lastTouchTimes[sample.id] = timestamp
        }
        let move = handleMoveForCurrentMode(
            MoveContext(
                samples: samples,
                timestamp: timestamp,
                previousTouches: previousTouches,
                previousCentroid: previousCentroid,
                previousTimes: previousTimes,
                surface: surface
            ),
            cursor: &cursor
        )
        return press.isEmpty ? move : TrackpadGestureOutput(events: press + move.events, haptic: move.haptic)
    }

    mutating func touchesEnded(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        for sample in samples {
            activeTouches.removeValue(forKey: sample.id)
            lastTouchTimes.removeValue(forKey: sample.id)
        }
        let output = endDragLock(endedSamples: samples, at: timestamp, cursor: &cursor)
            ?? finishTouches(endedSamples: samples, at: timestamp, cursor: &cursor)
        syncButton(to: &cursor)
        return output
    }

    mutating func cancelActiveTouches(
        cursor: inout PredictedCursorState,
        emitScrollCancel: Bool = false
    ) -> TrackpadGestureOutput {
        let wasDragging = isDragging || buttonHold.isDown
        let wasScrolling = mode == .twoFingerScroll
        activeTouches.removeAll()
        lastTouchTimes.removeAll()
        mode = .idle
        buttonHold = .none
        scrollVelocityTracker.reset()
        cursor.resetCueAndDrag()
        cursor.dragLock = .none
        var events: [InputEvent] = []
        if wasDragging {
            events += buttonOutput(isDown: false, cursor: cursor).events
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
