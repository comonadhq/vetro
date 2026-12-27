import CoreGraphics
import CoreProtocol
import Foundation

extension DirectPictureTouchEngine {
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
        isLeftFree: Bool,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard let current = activeTouches[candidate.touchID],
              Self.distance(from: candidate.startPoint, to: current) > Self.dragActivationDriftPoints
        else {
            return .empty
        }
        guard isLeftFree else {
            mode = .suppressed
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
            let step = scrollSteps.next(dx: dx, dy: dy)
            return TrackpadGestureOutput(
                events: [
                    .pointerMove(normalizedX: Float(mapped.x), normalizedY: Float(mapped.y)),
                    .scroll(deltaX: step.x, deltaY: step.y, isPrecise: true, phase: .active(.began))
                ],
                haptic: nil
            )
        }
        let shouldDisqualify = drifted || isLikelyPinch
        if shouldDisqualify, !candidate.tapDisqualified {
            mode = .twoFingerCandidate(candidate.withoutTap)
        }
        return .empty
    }

    var needsTheSameSize: Bool {
        switch mode {
        case .content, .singleFingerCandidate, .dragging: start.rules == .content
        case .idle, .twoFingerCandidate, .twoFingerScroll, .swipePending, .swipeCommitted, .suppressed: false
        }
    }

    mutating func pictureMoved(by step: CGVector) {
        guard !needsTheSameSize else {
            return
        }
        activeTouches = activeTouches.mapValues { $0.moved(by: step) }
        if case let .twoFingerCandidate(candidate) = mode {
            mode = .twoFingerCandidate(TwoFingerCandidateState(
                startPoints: candidate.startPoints.mapValues { $0.moved(by: step) },
                startCentroid: candidate.startCentroid.moved(by: step),
                startSpread: candidate.startSpread,
                startTime: candidate.startTime,
                tapDisqualified: candidate.tapDisqualified
            ))
        }
    }

    var hasTwoStillFingers: Bool {
        if case .twoFingerCandidate = mode { activeTouches.count == 2 } else { false }
    }

    mutating func thumbsRested() {
        if hasTwoStillFingers {
            mode = .suppressed
        }
    }

    mutating func thumbsMoveOn(at timestamp: TimeInterval) {
        if mode == .suppressed, activeTouches.count == 2 {
            scrollVelocityTracker.reset(at: timestamp)
            mode = .twoFingerCandidate(makeTwoFingerCandidate(at: timestamp).withoutTap)
        }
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
        let target = tapPosition(for: candidate, target: cursor.normalizedPoint(
            for: candidate.startPoint,
            in: viewport.containerSize,
            videoSize: viewport.videoSize
        ))
        let mapped = cursor.applyAbsolutePosition(normalizedX: target.x, normalizedY: target.y, isFromMouse: false)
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

    mutating func tapPosition(for candidate: SingleFingerCandidateState, target: CGPoint) -> CGPoint {
        if let lastTap,
           candidate.startTime - lastTap.time <= Self.secondTapMaxIntervalSeconds,
           Self.distance(from: lastTap.point, to: candidate.startPoint) <= Self.secondTapReachPoints {
            self.lastTap = Tap(point: lastTap.point, time: candidate.startTime, position: lastTap.position)
            return lastTap.position
        }
        lastTap = Tap(point: candidate.startPoint, time: candidate.startTime, position: target)
        return target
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
        return cursor.applyAbsolutePosition(normalizedX: mapped.x, normalizedY: mapped.y, isFromMouse: false)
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

private extension CGPoint {
    func moved(by step: CGVector) -> CGPoint {
        CGPoint(x: x + step.dx, y: y + step.dy)
    }
}
