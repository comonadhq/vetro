import CoreGraphics
import CoreProtocol
import Foundation

struct DirectPictureTouchEngine: Equatable, Sendable {
    static let singleTapMaxDurationSeconds: TimeInterval = 0.30
    static let twoFingerTapMaxDurationSeconds: TimeInterval = 0.30
    static let dragActivationDriftPoints: CGFloat = 10.0
    static let twoFingerPanThresholdPoints: CGFloat = 12.0
    static let pinchSpreadSuppressionPoints: CGFloat = 16.0
    static let earlyDragSwipePromotionWindowSeconds: TimeInterval = 0.18

    struct SingleFingerCandidateState: Equatable, Sendable {
        let touchID: Int
        let startPoint: CGPoint
        let startTime: TimeInterval
    }

    typealias TwoFingerCandidateState = TrackpadGestureEngine.TwoFingerCandidateState

    enum Mode: Equatable, Sendable {
        case idle
        case singleFingerCandidate(SingleFingerCandidateState)
        case dragging(touchID: Int, startedAt: TimeInterval)
        case content(ContentTouch)
        case twoFingerCandidate(TwoFingerCandidateState)
        case twoFingerScroll
        case swipePending(fingerCount: Int, startCentroid: CGPoint)
        case swipeCommitted
        case suppressed
    }

    struct Viewport: Equatable, Sendable {
        let containerSize: CGSize
        let videoSize: CGSize

        var isValid: Bool {
            containerSize.width > 0 && containerSize.height > 0
        }
    }

    struct Tap: Equatable, Sendable {
        let point: CGPoint
        let time: TimeInterval
        let position: CGPoint
    }

    static let secondTapReachPoints: CGFloat = 24
    static let secondTapMaxIntervalSeconds: TimeInterval = 0.5

    var activeTouches: [Int: CGPoint] = [:]
    var lastTap: Tap?
    var mode: Mode = .idle
    var scrollVelocityTracker = ScrollVelocityTracker()
    var start = TouchStart.classic
    var scrollSteps = ScrollSteps.raw
    var menuQuestion: MenuQuestion?

    var isDragging: Bool {
        switch mode {
        case .dragging: true
        case let .content(touch): touch.holdsButton
        case .idle, .singleFingerCandidate, .twoFingerCandidate, .twoFingerScroll, .swipePending, .swipeCommitted,
             .suppressed: false
        }
    }

    private var hasOpenScroll: Bool {
        switch mode {
        case .twoFingerScroll: true
        case let .content(touch): touch.hasOpenScroll
        case .idle, .singleFingerCandidate, .dragging, .twoFingerCandidate, .swipePending, .swipeCommitted,
             .suppressed: false
        }
    }

    var blocksPinch: Bool {
        switch mode {
        case .dragging, .swipePending, .swipeCommitted:
            true
        case let .content(touch):
            touch.holdsButton
        case .idle, .singleFingerCandidate, .twoFingerCandidate, .twoFingerScroll, .suppressed:
            false
        }
    }

    mutating func touchesBegan(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        containerSize: CGSize,
        start: TouchStart = .classic,
        isLeftFree: Bool = true,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard containerSize.width > 0, containerSize.height > 0 else {
            return .empty
        }
        let due = advance(to: timestamp, isLeftFree: isLeftFree, cursor: &cursor)
        for sample in samples {
            activeTouches[sample.id] = sample.location
        }
        if mode == .idle {
            self.start = start
            scrollSteps = start.steps
            menuQuestion = nil
        }
        let output: TrackpadGestureOutput = if mode == .idle, start.rules == .content, activeTouches.count == 1,
                                               let first = samples.first {
            beginContent(first, at: timestamp, containerSize: containerSize, cursor: cursor)
        } else {
            updateModeOnTouchDown(samples: samples, at: timestamp, cursor: &cursor)
        }
        cursor.isDragging = isDragging
        return due.followed(by: output)
    }

    mutating func touchesMoved(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        containerSize: CGSize,
        videoSize: CGSize,
        isLeftFree: Bool = true,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let viewport = Viewport(containerSize: containerSize, videoSize: videoSize)
        guard viewport.isValid else {
            return .empty
        }
        let due = advance(to: timestamp, isLeftFree: isLeftFree, cursor: &cursor)
        let previousCentroid = currentCentroid()
        for sample in samples where activeTouches[sample.id] != nil {
            activeTouches[sample.id] = sample.location
        }
        switch mode {
        case let .singleFingerCandidate(candidate):
            return handleSingleCandidateMove(
                candidate: candidate,
                at: timestamp,
                viewport: viewport,
                isLeftFree: isLeftFree,
                cursor: &cursor
            )
        case let .content(touch):
            return due.followed(by: moveContent(touch, at: timestamp, isLeftFree: isLeftFree, cursor: &cursor))
        case let .dragging(touchID, _):
            guard let current = activeTouches[touchID] else {
                return .empty
            }
            let mapped = mapAndApply(current, viewport: viewport, cursor: &cursor)
            return TrackpadGestureOutput(
                events: [.pointerMove(normalizedX: Float(mapped.x), normalizedY: Float(mapped.y))],
                haptic: nil
            )
        case let .twoFingerCandidate(candidate):
            return handleTwoFingerCandidateMove(
                candidate: candidate,
                previousCentroid: previousCentroid,
                at: timestamp,
                viewport: viewport,
                cursor: &cursor
            )
        case .twoFingerScroll:
            guard activeTouches.count >= 2 else {
                return .empty
            }
            let nextCentroid = currentCentroid()
            let dx = nextCentroid.x - previousCentroid.x
            let dy = nextCentroid.y - previousCentroid.y
            scrollVelocityTracker.record(dx: dx, dy: dy, at: timestamp)
            let step = scrollSteps.next(dx: dx, dy: dy)
            guard start.rules == .classic || step != (0, 0) else {
                return .empty
            }
            return TrackpadGestureOutput(
                events: [.scroll(deltaX: step.x, deltaY: step.y, isPrecise: true, phase: .active(.changed))]
            )
        case let .swipePending(fingerCount, startCentroid):
            return handleSwipeMove(fingerCount: fingerCount, startCentroid: startCentroid)
        case .idle, .swipeCommitted, .suppressed:
            return .empty
        }
    }

    mutating func touchesEnded(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        containerSize: CGSize,
        videoSize: CGSize,
        cursor: inout PredictedCursorState,
        allowDragLiftMove: Bool = true,
        isLeftFree: Bool = true
    ) -> TrackpadGestureOutput {
        let settled = settleContent(samples, at: timestamp, isLeftFree: isLeftFree, cursor: &cursor)
        for sample in samples {
            activeTouches.removeValue(forKey: sample.id)
        }
        if case let .content(touch) = mode {
            let finished = finishContent(touch, at: timestamp, isLeftFree: isLeftFree, cursor: &cursor)
            return settled.followed(by: finished)
        }
        if case .singleFingerCandidate = mode, !isLeftFree {
            mode = activeTouches.isEmpty ? .idle : .suppressed
            return settled
        }
        return settled.followed(by: liftFingers(
            samples,
            at: timestamp,
            viewport: Viewport(containerSize: containerSize, videoSize: videoSize),
            cursor: &cursor,
            allowDragLiftMove: allowDragLiftMove
        ))
    }

    private mutating func liftFingers(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        viewport: Viewport,
        cursor: inout PredictedCursorState,
        allowDragLiftMove: Bool
    ) -> TrackpadGestureOutput {
        switch mode {
        case let .singleFingerCandidate(candidate):
            return finishSingleFingerCandidate(
                candidate: candidate,
                endedSamples: samples,
                at: timestamp,
                viewport: viewport,
                cursor: &cursor
            )
        case let .dragging(touchID, _):
            return finishDragging(
                touchID: touchID,
                endedSamples: samples,
                viewport: viewport,
                cursor: &cursor,
                allowLiftMove: allowDragLiftMove
            )
        case let .twoFingerCandidate(candidate):
            return finishTwoFingerCandidate(
                candidate: candidate,
                endedSamples: samples,
                at: timestamp,
                viewport: viewport,
                cursor: &cursor
            )
        case .twoFingerScroll:
            guard activeTouches.count < 2 else {
                return .empty
            }
            mode = activeTouches.isEmpty ? .idle : .suppressed
            let velocity = scrollVelocityTracker.velocity(at: timestamp)
            scrollVelocityTracker.reset()
            let coast = ScrollMomentumCoast(velocityX: velocity.dx, velocityY: velocity.dy, steps: scrollSteps)
            return TrackpadGestureOutput(
                events: [.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.ended))],
                haptic: nil,
                momentumCoast: coast
            )
        case let .swipePending(fingerCount, _):
            if activeTouches.count < 3 {
                mode = activeTouches.isEmpty ? .idle : .suppressed
            } else if activeTouches.count != fingerCount {
                mode = .swipePending(fingerCount: activeTouches.count, startCentroid: currentCentroid())
            }
            return .empty
        case .swipeCommitted, .suppressed:
            if activeTouches.isEmpty {
                mode = .idle
            }
            return .empty
        case .idle, .content:
            return .empty
        }
    }

    mutating func cancelActiveTouches(
        cursor: inout PredictedCursorState,
        emitScrollCancel: Bool = false
    ) -> TrackpadGestureOutput {
        let wasDragging = isDragging
        let wasScrolling = hasOpenScroll
        menuQuestion = nil
        activeTouches.removeAll()
        mode = .idle
        scrollVelocityTracker.reset()
        cursor.isDragging = false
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
        return TrackpadGestureOutput(events: events, haptic: nil)
    }
}

extension DirectPictureTouchEngine {
    mutating func updateModeOnTouchDown(
        samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let count = activeTouches.count
        switch mode {
        case .idle:
            enterInitialModeOnTouchDown(samples: samples, count: count, at: timestamp)
            return .empty
        case let .content(touch):
            return addFinger(to: touch, count: count, at: timestamp, cursor: &cursor)
        case .singleFingerCandidate:
            promoteSingleCandidateOnTouchDown(count: count, at: timestamp)
            return .empty
        case .twoFingerCandidate where count >= 3:
            mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            return .empty
        case .twoFingerScroll where count >= 3:
            scrollVelocityTracker.reset()
            mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            return TrackpadGestureOutput(
                events: [.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.cancelled))],
                haptic: nil
            )
        case let .dragging(_, startedAt)
            where count >= 3 && timestamp - startedAt <= Self.earlyDragSwipePromotionWindowSeconds:
            mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            cursor.isDragging = false
            let pos = cursor.normalizedPosition
            return TrackpadGestureOutput(
                events: [
                    .pointerButton(button: .left, isDown: false, normalizedX: Float(pos.x), normalizedY: Float(pos.y))
                ],
                haptic: nil
            )
        case let .swipePending(fingerCount, _) where count != fingerCount:
            mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            return .empty
        case .dragging, .twoFingerCandidate, .twoFingerScroll, .swipePending, .swipeCommitted, .suppressed:
            return .empty
        }
    }

    mutating func enterInitialModeOnTouchDown(
        samples: [TrackpadTouchSample],
        count: Int,
        at timestamp: TimeInterval
    ) {
        if count == 1, let first = samples.first {
            mode = .singleFingerCandidate(
                SingleFingerCandidateState(touchID: first.id, startPoint: first.location, startTime: timestamp)
            )
        } else {
            promoteSingleCandidateOnTouchDown(count: count, at: timestamp)
        }
    }

    mutating func promoteSingleCandidateOnTouchDown(
        count: Int,
        at timestamp: TimeInterval,
        tapDisqualified: Bool = false
    ) {
        if count == 2 {
            scrollVelocityTracker.reset(at: timestamp)
            let candidate = makeTwoFingerCandidate(at: timestamp)
            mode = .twoFingerCandidate(tapDisqualified ? candidate.withoutTap : candidate)
        } else if count >= 3 {
            mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
        }
    }
}
