import CoreGraphics
import CoreProtocol
import Foundation

extension TrackpadGestureEngine {
    struct MoveContext {
        let samples: [TrackpadTouchSample]
        let timestamp: TimeInterval
        let previousTouches: [Int: CGPoint]
        let previousCentroid: CGPoint
        let surfaceSize: CGSize
    }

    mutating func updateModeOnTouchDown(
        samples: [TrackpadTouchSample],
        at timestamp: TimeInterval
    ) -> TrackpadGestureOutput {
        let count = activeTouches.count
        switch mode {
        case .idle:
            mode = initialMode(touchCount: count, firstSample: samples.first, at: timestamp)
            if case .twoFingerCandidate = mode {
                scrollVelocityTracker.reset(at: timestamp)
            }
            return .empty
        case .singleFingerCandidate, .singleFingerMove:
            if count == 2 {
                scrollVelocityTracker.reset(at: timestamp)
                mode = .twoFingerCandidate(makeTwoFingerCandidate(at: timestamp))
            } else if count >= 3 {
                mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            }
            return .empty
        case let .holdCueArmed(cue):
            if count >= 3 {
                mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            } else if cue.dragTouchID == nil,
                      let second = samples.first(where: { $0.id != cue.anchorTouchID }) {
                mode = .holdCueArmed(
                    HoldCueState(anchorTouchID: cue.anchorTouchID, anchorStart: cue.anchorStart, dragTouchID: second.id)
                )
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
        case let .swipePending(fingerCount, _):
            if count != fingerCount {
                mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            }
            return .empty
        case .dragging, .twoFingerCandidate, .twoFingerScroll, .swipeCommitted:
            return .empty
        }
    }

    func initialMode(
        touchCount: Int,
        firstSample: TrackpadTouchSample?,
        at timestamp: TimeInterval
    ) -> Mode {
        if touchCount == 1, let first = firstSample {
            return .singleFingerCandidate(touchID: first.id, startPoint: first.location, startTime: timestamp)
        }
        if touchCount == 2 {
            return .twoFingerCandidate(makeTwoFingerCandidate(at: timestamp))
        }
        if touchCount >= 3 {
            return .swipePending(fingerCount: touchCount, startCentroid: currentCentroid())
        }
        return .idle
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

    mutating func handleMoveForCurrentMode(
        _ context: MoveContext,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        switch mode {
        case let .singleFingerCandidate(touchID, startPoint, _):
            handleSingleCandidateMove(
                touchID: touchID,
                startPoint: startPoint,
                previousTouches: context.previousTouches,
                surfaceSize: context.surfaceSize,
                cursor: &cursor
            )
        case .singleFingerMove:
            handleRelativeMove(
                samples: context.samples,
                previousTouches: context.previousTouches,
                surfaceSize: context.surfaceSize,
                cursor: &cursor
            )
        case let .holdCueArmed(cue):
            handleHoldCueMove(
                cue: cue,
                previousTouches: context.previousTouches,
                surfaceSize: context.surfaceSize,
                cursor: &cursor
            )
        case let .dragging(_, dragTouchID):
            handleDragMove(
                dragTouchID: dragTouchID,
                previousTouches: context.previousTouches,
                surfaceSize: context.surfaceSize,
                cursor: &cursor
            )
        case let .twoFingerCandidate(candidate):
            handleTwoFingerCandidateMove(
                candidate: candidate,
                previousCentroid: context.previousCentroid,
                at: context.timestamp
            )
        case .twoFingerScroll:
            emitTrackedScroll(
                dx: currentCentroid().x - context.previousCentroid.x,
                dy: currentCentroid().y - context.previousCentroid.y,
                at: context.timestamp,
                phase: .active(.changed)
            )
        case let .swipePending(fingerCount, startCentroid):
            handleSwipeMove(fingerCount: fingerCount, startCentroid: startCentroid)
        case .idle, .swipeCommitted:
            .empty
        }
    }

    mutating func handleSingleCandidateMove(
        touchID: Int,
        startPoint: CGPoint,
        previousTouches: [Int: CGPoint],
        surfaceSize: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard let current = activeTouches[touchID],
              let previous = previousTouches[touchID],
              Self.distance(from: startPoint, to: current) > Self.tapMaxDriftPoints
        else {
            return .empty
        }
        mode = .singleFingerMove
        return emitPointerDelta(
            dx: current.x - previous.x,
            dy: current.y - previous.y,
            surfaceSize: surfaceSize,
            cursor: &cursor
        )
    }

    func handleRelativeMove(
        samples: [TrackpadTouchSample],
        previousTouches: [Int: CGPoint],
        surfaceSize: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard let sample = samples.first, let prev = previousTouches[sample.id] else {
            return .empty
        }
        return emitPointerDelta(
            dx: sample.location.x - prev.x,
            dy: sample.location.y - prev.y,
            surfaceSize: surfaceSize,
            cursor: &cursor
        )
    }

    func handleDragMove(
        dragTouchID: Int,
        previousTouches: [Int: CGPoint],
        surfaceSize: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard let current = activeTouches[dragTouchID], let prev = previousTouches[dragTouchID] else {
            return .empty
        }
        return emitPointerDelta(
            dx: current.x - prev.x,
            dy: current.y - prev.y,
            surfaceSize: surfaceSize,
            cursor: &cursor
        )
    }

    mutating func handleTwoFingerCandidateMove(
        candidate: TwoFingerCandidateState,
        previousCentroid: CGPoint,
        at timestamp: TimeInterval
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
           centroidDrift > Self.twoFingerTapMaxDriftPoints,
           spreadDelta <= max(centroidDrift * 0.75, Self.pinchSpreadSuppressionPoints) {
            mode = .twoFingerScroll
            return emitTrackedScroll(
                dx: nextCentroid.x - previousCentroid.x,
                dy: nextCentroid.y - previousCentroid.y,
                at: timestamp,
                phase: .active(.began)
            )
        }
        if drifted || isLikelyPinch, !candidate.tapDisqualified {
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

    func exceededTwoFingerDrift(touches: [Int: CGPoint], startPoints: [Int: CGPoint]) -> Bool {
        touches.contains { id, location in
            guard let start = startPoints[id] else {
                return false
            }
            return Self.distance(from: start, to: location) > Self.twoFingerTapMaxDriftPoints
        }
    }

    mutating func handleSwipeMove(fingerCount: Int, startCentroid: CGPoint) -> TrackpadGestureOutput {
        guard activeTouches.count == fingerCount,
              let fingers = SwipeFingers(touchCount: fingerCount),
              case let .action(action) = Self.detectSwipe(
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

    mutating func handleHoldCueMove(
        cue: HoldCueState,
        previousTouches: [Int: CGPoint],
        surfaceSize: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard let moverID = cue.dragTouchID else {
            guard let current = activeTouches[cue.anchorTouchID],
                  let previous = previousTouches[cue.anchorTouchID],
                  Self.distance(from: cue.anchorStart, to: current) > Self.tapMaxDriftPoints
            else {
                return .empty
            }
            mode = .singleFingerMove
            cursor.isHoldCueActive = false
            return emitPointerDelta(
                dx: current.x - previous.x,
                dy: current.y - previous.y,
                surfaceSize: surfaceSize,
                cursor: &cursor
            )
        }
        guard let current = activeTouches[moverID], let previous = previousTouches[moverID] else {
            return .empty
        }
        let dx = current.x - previous.x
        let dy = current.y - previous.y
        guard abs(dx) > 0.5 || abs(dy) > 0.5 else {
            return .empty
        }
        mode = .dragging(anchorTouchID: cue.anchorTouchID, dragTouchID: moverID)
        cursor.isHoldCueActive = false
        cursor.isDragging = true
        let startPos = cursor.normalizedPosition
        let downEvent = InputEvent.pointerButton(
            button: .left,
            isDown: true,
            normalizedX: Float(startPos.x),
            normalizedY: Float(startPos.y)
        )
        let movedPos = cursor.applyRelativeDelta(dx: dx, dy: dy, surfaceSize: surfaceSize)
        let moveEvent = InputEvent.pointerMove(normalizedX: Float(movedPos.x), normalizedY: Float(movedPos.y))
        return TrackpadGestureOutput(events: [downEvent, moveEvent], haptic: nil)
    }

    mutating func finishTouches(
        endedSamples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        switch mode {
        case let .singleFingerCandidate(touchID, startPoint, startTime):
            guard activeTouches.isEmpty else {
                return .empty
            }
            mode = .idle
            let endPoint = endedSamples.first(where: { $0.id == touchID })?.location ?? startPoint
            if timestamp - startTime <= Self.singleTapMaxDurationSeconds,
               Self.distance(from: startPoint, to: endPoint) <= Self.tapMaxDriftPoints {
                return emitClick(button: .left, cursor: cursor)
            }
            return .empty
        case let .twoFingerCandidate(candidate):
            let endedMap = Dictionary(uniqueKeysWithValues: endedSamples.map { ($0.id, $0.location) })
            if candidate.tapDisqualified
                || exceededTwoFingerDrift(touches: endedMap, startPoints: candidate.startPoints) {
                mode = .idle
                return .empty
            }
            guard activeTouches.isEmpty else {
                return .empty
            }
            mode = .idle
            if timestamp - candidate.startTime <= Self.twoFingerTapMaxDurationSeconds {
                return emitClick(button: .right, cursor: cursor)
            }
            return .empty
        case let .dragging(_, dragTouchID):
            guard activeTouches.isEmpty || endedSamples.contains(where: { $0.id == dragTouchID }) else {
                return .empty
            }
            mode = .idle
            cursor.resetCueAndDrag()
            let pos = cursor.normalizedPosition
            return TrackpadGestureOutput(
                events: [
                    .pointerButton(button: .left, isDown: false, normalizedX: Float(pos.x), normalizedY: Float(pos.y))
                ],
                haptic: .dragEnded
            )
        case let .holdCueArmed(cue):
            finishHoldCueArmed(cue: cue, endedSamples: endedSamples, cursor: &cursor)
            return .empty
        case .twoFingerScroll:
            return finishTwoFingerScroll(at: timestamp, cursor: &cursor)
        case .swipePending, .singleFingerMove, .swipeCommitted, .idle:
            finishActiveContacts(cursor: &cursor)
            return .empty
        }
    }

    mutating func finishTwoFingerScroll(
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard activeTouches.count < minimumContacts(for: .twoFingerScroll) else {
            return .empty
        }
        mode = .idle
        cursor.resetCueAndDrag()
        let velocity = scrollVelocityTracker.velocity(at: timestamp)
        scrollVelocityTracker.reset()
        let coast = ScrollMomentumCoast(velocityX: Double(velocity.dx), velocityY: Double(velocity.dy))
        return TrackpadGestureOutput(
            events: [.scroll(deltaX: 0, deltaY: 0, isPrecise: true, phase: .active(.ended))],
            haptic: nil,
            momentumCoast: coast
        )
    }

    func minimumContacts(for currentMode: Mode) -> Int {
        switch currentMode {
        case .twoFingerScroll:
            2
        case .swipePending:
            3
        default:
            1
        }
    }

    mutating func finishActiveContacts(cursor: inout PredictedCursorState) {
        if activeTouches.count < minimumContacts(for: mode) {
            mode = .idle
            cursor.resetCueAndDrag()
        } else if case let .swipePending(fingerCount, _) = mode, activeTouches.count != fingerCount {
            mode = .swipePending(fingerCount: activeTouches.count, startCentroid: currentCentroid())
        }
    }

    mutating func finishHoldCueArmed(
        cue: HoldCueState,
        endedSamples: [TrackpadTouchSample],
        cursor: inout PredictedCursorState
    ) {
        if activeTouches.isEmpty || endedSamples.contains(where: { $0.id == cue.anchorTouchID }) {
            mode = .idle
            cursor.resetCueAndDrag()
        } else if let dragID = cue.dragTouchID, endedSamples.contains(where: { $0.id == dragID }) {
            mode = .holdCueArmed(
                HoldCueState(anchorTouchID: cue.anchorTouchID, anchorStart: cue.anchorStart, dragTouchID: nil)
            )
        }
    }

    func emitPointerDelta(
        dx: CGFloat,
        dy: CGFloat,
        surfaceSize: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let next = cursor.applyRelativeDelta(dx: dx, dy: dy, surfaceSize: surfaceSize)
        return TrackpadGestureOutput(
            events: [.pointerMove(normalizedX: Float(next.x), normalizedY: Float(next.y))],
            haptic: nil
        )
    }

    func emitClick(button: MouseButton, cursor: PredictedCursorState) -> TrackpadGestureOutput {
        let x = Float(cursor.normalizedPosition.x)
        let y = Float(cursor.normalizedPosition.y)
        return TrackpadGestureOutput(
            events: [
                .pointerButton(button: button, isDown: true, normalizedX: x, normalizedY: y),
                .pointerButton(button: button, isDown: false, normalizedX: x, normalizedY: y)
            ],
            haptic: nil
        )
    }

    mutating func emitTrackedScroll(
        dx: CGFloat,
        dy: CGFloat,
        at timestamp: TimeInterval,
        phase: ScrollGesturePhase
    ) -> TrackpadGestureOutput {
        scrollVelocityTracker.record(dx: dx, dy: dy, at: timestamp)
        return TrackpadGestureOutput(
            events: [.scroll(deltaX: Float(dx), deltaY: Float(dy), isPrecise: true, phase: phase)],
            haptic: nil
        )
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
