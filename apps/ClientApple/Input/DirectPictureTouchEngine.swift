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

    struct TwoFingerCandidateState: Equatable, Sendable {
        let startPoints: [Int: CGPoint]
        let startCentroid: CGPoint
        let startSpread: CGFloat
        let startTime: TimeInterval
        let tapDisqualified: Bool
    }

    enum Mode: Equatable, Sendable {
        case idle
        case singleFingerCandidate(SingleFingerCandidateState)
        case dragging(touchID: Int, startedAt: TimeInterval)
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

    var activeTouches: [Int: CGPoint] = [:]
    var mode: Mode = .idle
    var scrollVelocityTracker = ScrollVelocityTracker()

    var isDragging: Bool {
        if case .dragging = mode {
            return true
        }
        return false
    }

    var blocksPinch: Bool {
        switch mode {
        case .dragging, .swipePending, .swipeCommitted:
            true
        case .idle, .singleFingerCandidate, .twoFingerCandidate, .twoFingerScroll, .suppressed:
            false
        }
    }

    mutating func touchesBegan(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        containerSize: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard containerSize.width > 0, containerSize.height > 0 else {
            return .empty
        }
        for sample in samples {
            activeTouches[sample.id] = sample.location
        }
        let output = updateModeOnTouchDown(samples: samples, at: timestamp, cursor: &cursor)
        cursor.isDragging = isDragging
        return output
    }

    mutating func touchesMoved(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        containerSize: CGSize,
        videoSize: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let viewport = Viewport(containerSize: containerSize, videoSize: videoSize)
        guard viewport.isValid else {
            return .empty
        }
        let previousCentroid = currentCentroid()
        for sample in samples {
            activeTouches[sample.id] = sample.location
        }
        switch mode {
        case let .singleFingerCandidate(candidate):
            return handleSingleCandidateMove(
                candidate: candidate,
                at: timestamp,
                viewport: viewport,
                cursor: &cursor
            )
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
            return TrackpadGestureOutput(
                events: [.scroll(deltaX: Float(dx), deltaY: Float(dy), isPrecise: true, phase: .active(.changed))],
                haptic: nil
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
        allowDragLiftMove: Bool = true
    ) -> TrackpadGestureOutput {
        let viewport = Viewport(containerSize: containerSize, videoSize: videoSize)
        for sample in samples {
            activeTouches.removeValue(forKey: sample.id)
        }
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
            let coast = ScrollMomentumCoast(velocityX: Double(velocity.dx), velocityY: Double(velocity.dy))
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
        case .idle:
            return .empty
        }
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

private extension DirectPictureTouchEngine {
    mutating func updateModeOnTouchDown(
        samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let count = activeTouches.count
        switch mode {
        case .idle:
            if count == 1, let first = samples.first {
                mode = .singleFingerCandidate(
                    SingleFingerCandidateState(touchID: first.id, startPoint: first.location, startTime: timestamp)
                )
            } else if count == 2 {
                scrollVelocityTracker.reset(at: timestamp)
                mode = .twoFingerCandidate(makeTwoFingerCandidate(at: timestamp))
            } else if count >= 3 {
                mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            }
            return .empty
        case .singleFingerCandidate:
            if count == 2 {
                scrollVelocityTracker.reset(at: timestamp)
                mode = .twoFingerCandidate(makeTwoFingerCandidate(at: timestamp))
            } else if count >= 3 {
                mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            }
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
        case let .swipePending(fingerCount, _):
            if count != fingerCount {
                mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            }
            return .empty
        case .dragging, .twoFingerCandidate, .twoFingerScroll, .swipeCommitted, .suppressed:
            return .empty
        }
    }

    mutating func handleSwipeMove(fingerCount: Int, startCentroid: CGPoint) -> TrackpadGestureOutput {
        guard activeTouches.count == fingerCount,
              let fingers = SwipeFingers(touchCount: fingerCount),
              case let .action(action) = TrackpadGestureEngine.detectSwipe(
                  fingers: fingers,
                  from: startCentroid,
                  to: currentCentroid()
              )
        else {
            return .empty
        }
        mode = .swipeCommitted
        return TrackpadGestureOutput(events: [.systemAction(action)], haptic: nil)
    }

    func makeTwoFingerCandidate(at timestamp: TimeInterval) -> TwoFingerCandidateState {
        TwoFingerCandidateState(
            startPoints: activeTouches,
            startCentroid: currentCentroid(),
            startSpread: currentTwoFingerSpread(),
            startTime: timestamp,
            tapDisqualified: false
        )
    }

    mutating func handleSingleCandidateMove(
        candidate: SingleFingerCandidateState,
        at timestamp: TimeInterval,
        viewport: Viewport,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard let current = activeTouches[candidate.touchID],
              Self.distance(from: candidate.startPoint, to: current) > Self.dragActivationDriftPoints
        else {
            return .empty
        }
        mode = .dragging(touchID: candidate.touchID, startedAt: timestamp)
        cursor.isDragging = true
        let startNorm = mapAndApply(candidate.startPoint, viewport: viewport, cursor: &cursor)
        let currentNorm = mapAndApply(current, viewport: viewport, cursor: &cursor)
        return TrackpadGestureOutput(
            events: [
                .pointerMove(normalizedX: Float(startNorm.x), normalizedY: Float(startNorm.y)),
                .pointerButton(
                    button: .left,
                    isDown: true,
                    normalizedX: Float(startNorm.x),
                    normalizedY: Float(startNorm.y)
                ),
                .pointerMove(normalizedX: Float(currentNorm.x), normalizedY: Float(currentNorm.y))
            ],
            haptic: nil
        )
    }

    mutating func handleTwoFingerCandidateMove(
        candidate: TwoFingerCandidateState,
        previousCentroid: CGPoint,
        at timestamp: TimeInterval,
        viewport: Viewport,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let drifted = candidate.tapDisqualified
            || exceededTwoFingerDrift(touches: activeTouches, startPoints: candidate.startPoints)
        guard activeTouches.count >= 2 else {
            if drifted {
                mode = .idle
            }
            return .empty
        }
        let nextCentroid = currentCentroid()
        let centroidDrift = Self.distance(from: candidate.startCentroid, to: nextCentroid)
        let spreadDelta = abs(currentTwoFingerSpread() - candidate.startSpread)
        let isLikelyPinch = spreadDelta >= Self.pinchSpreadSuppressionPoints && spreadDelta > centroidDrift
        if !isLikelyPinch,
           centroidDrift > Self.twoFingerPanThresholdPoints,
           spreadDelta <= max(centroidDrift * 0.75, Self.pinchSpreadSuppressionPoints) {
            mode = .twoFingerScroll
            let mapped = mapAndApply(nextCentroid, viewport: viewport, cursor: &cursor)
            let dx = nextCentroid.x - previousCentroid.x
            let dy = nextCentroid.y - previousCentroid.y
            scrollVelocityTracker.record(dx: dx, dy: dy, at: timestamp)
            return TrackpadGestureOutput(
                events: [
                    .pointerMove(normalizedX: Float(mapped.x), normalizedY: Float(mapped.y)),
                    .scroll(deltaX: Float(dx), deltaY: Float(dy), isPrecise: true, phase: .active(.began))
                ],
                haptic: nil
            )
        }
        let shouldDisqualify = drifted || isLikelyPinch
        if shouldDisqualify, !candidate.tapDisqualified {
            mode = .twoFingerCandidate(
                TwoFingerCandidateState(
                    startPoints: candidate.startPoints,
                    startCentroid: candidate.startCentroid,
                    startSpread: candidate.startSpread,
                    startTime: candidate.startTime,
                    tapDisqualified: true
                )
            )
        }
        return .empty
    }

    mutating func finishSingleFingerCandidate(
        candidate: SingleFingerCandidateState,
        endedSamples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        viewport: Viewport,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard activeTouches.isEmpty else {
            return .empty
        }
        mode = .idle
        guard viewport.isValid else {
            return .empty
        }
        let endPoint = endedSamples.first(where: { $0.id == candidate.touchID })?.location ?? candidate.startPoint
        guard timestamp - candidate.startTime <= Self.singleTapMaxDurationSeconds,
              Self.distance(from: candidate.startPoint, to: endPoint) <= Self.dragActivationDriftPoints
        else {
            return .empty
        }
        let mapped = mapAndApply(candidate.startPoint, viewport: viewport, cursor: &cursor)
        let x = Float(mapped.x)
        let y = Float(mapped.y)
        return TrackpadGestureOutput(
            events: [
                .pointerMove(normalizedX: x, normalizedY: y),
                .pointerButton(button: .left, isDown: true, normalizedX: x, normalizedY: y),
                .pointerButton(button: .left, isDown: false, normalizedX: x, normalizedY: y)
            ],
            haptic: nil
        )
    }

    mutating func finishDragging(
        touchID: Int,
        endedSamples: [TrackpadTouchSample],
        viewport: Viewport,
        cursor: inout PredictedCursorState,
        allowLiftMove: Bool
    ) -> TrackpadGestureOutput {
        guard activeTouches.isEmpty || endedSamples.contains(where: { $0.id == touchID }) else {
            return .empty
        }
        mode = activeTouches.isEmpty ? .idle : .suppressed
        cursor.isDragging = false
        var events: [InputEvent] = []
        if allowLiftMove,
           let endSample = endedSamples.first(where: { $0.id == touchID }),
           viewport.isValid {
            let previous = cursor.normalizedPosition
            let mapped = mapAndApply(endSample.location, viewport: viewport, cursor: &cursor)
            if abs(mapped.x - previous.x) > 1e-5 || abs(mapped.y - previous.y) > 1e-5 {
                events.append(.pointerMove(normalizedX: Float(mapped.x), normalizedY: Float(mapped.y)))
            }
        }
        let pos = cursor.normalizedPosition
        events.append(
            .pointerButton(button: .left, isDown: false, normalizedX: Float(pos.x), normalizedY: Float(pos.y))
        )
        return TrackpadGestureOutput(events: events, haptic: nil)
    }

    mutating func finishTwoFingerCandidate(
        candidate: TwoFingerCandidateState,
        endedSamples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        viewport: Viewport,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let endedMap = Dictionary(uniqueKeysWithValues: endedSamples.map { ($0.id, $0.location) })
        if candidate.tapDisqualified
            || exceededTwoFingerDrift(touches: endedMap, startPoints: candidate.startPoints) {
            mode = activeTouches.isEmpty ? .idle : .suppressed
            return .empty
        }
        guard activeTouches.isEmpty else {
            return .empty
        }
        mode = .idle
        guard viewport.isValid,
              timestamp - candidate.startTime <= Self.twoFingerTapMaxDurationSeconds
        else {
            return .empty
        }
        let mapped = mapAndApply(candidate.startCentroid, viewport: viewport, cursor: &cursor)
        let x = Float(mapped.x)
        let y = Float(mapped.y)
        return TrackpadGestureOutput(
            events: [
                .pointerMove(normalizedX: x, normalizedY: y),
                .pointerButton(button: .right, isDown: true, normalizedX: x, normalizedY: y),
                .pointerButton(button: .right, isDown: false, normalizedX: x, normalizedY: y)
            ],
            haptic: nil
        )
    }

    func mapAndApply(
        _ point: CGPoint,
        viewport: Viewport,
        cursor: inout PredictedCursorState
    ) -> CGPoint {
        let mapped = cursor.normalizedPoint(
            for: point,
            in: viewport.containerSize,
            videoSize: viewport.videoSize
        )
        return cursor.applyAbsolutePosition(normalizedX: mapped.x, normalizedY: mapped.y, followViewport: false)
    }

    func exceededTwoFingerDrift(touches: [Int: CGPoint], startPoints: [Int: CGPoint]) -> Bool {
        touches.contains { id, location in
            guard let start = startPoints[id] else {
                return false
            }
            return Self.distance(from: start, to: location) > Self.twoFingerPanThresholdPoints
        }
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
}
