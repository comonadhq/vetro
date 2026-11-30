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

struct TrackpadGestureOutput: Equatable, Sendable {
    let events: [InputEvent]
    let haptic: TrackpadHapticCue?

    static let empty = Self(events: [], haptic: nil)
}

struct TrackpadGestureEngine: Equatable, Sendable {
    static let holdCueDurationSeconds: TimeInterval = 0.32
    static let singleTapMaxDurationSeconds: TimeInterval = 0.25
    static let twoFingerTapMaxDurationSeconds: TimeInterval = 0.30
    static let tapMaxDriftPoints: CGFloat = 10.0
    static let twoFingerTapMaxDriftPoints: CGFloat = 12.0
    static let threeFingerSwipeThresholdPoints: CGFloat = 48.0

    struct HoldCueState: Equatable {
        let anchorTouchID: Int
        let anchorStart: CGPoint
        let dragTouchID: Int?
    }

    enum Mode: Equatable {
        case idle
        case singleFingerCandidate(touchID: Int, startPoint: CGPoint, startTime: TimeInterval)
        case singleFingerMove
        case holdCueArmed(HoldCueState)
        case dragging(anchorTouchID: Int, dragTouchID: Int)
        case twoFingerCandidate(startCentroid: CGPoint, startTime: TimeInterval)
        case twoFingerScroll
        case threeFingerPending(startCentroid: CGPoint)
        case threeFingerCommitted
    }

    var activeTouches: [Int: CGPoint] = [:]
    var mode: Mode = .idle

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

    mutating func touchesBegan(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        surfaceSize _: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        for sample in samples {
            activeTouches[sample.id] = sample.location
        }
        updateModeOnTouchDown(samples: samples, at: timestamp)
        cursor.isHoldCueActive = isHoldCueArmed
        cursor.isDragging = isDragging
        return .empty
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
        at _: TimeInterval,
        surfaceSize: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let previousTouches = activeTouches
        let previousCentroid = currentCentroid()
        for sample in samples {
            activeTouches[sample.id] = sample.location
        }
        return handleMoveForCurrentMode(
            samples: samples,
            previousTouches: previousTouches,
            previousCentroid: previousCentroid,
            surfaceSize: surfaceSize,
            cursor: &cursor
        )
    }

    mutating func touchesEnded(
        _ samples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        surfaceSize _: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        for sample in samples {
            activeTouches.removeValue(forKey: sample.id)
        }
        return finishTouches(endedSamples: samples, at: timestamp, cursor: &cursor)
    }

    mutating func cancelActiveTouches(cursor: inout PredictedCursorState) -> TrackpadGestureOutput {
        let wasDragging = isDragging
        activeTouches.removeAll()
        mode = .idle
        cursor.resetCueAndDrag()
        guard wasDragging else {
            return .empty
        }
        let pos = cursor.normalizedPosition
        return TrackpadGestureOutput(
            events: [
                .pointerButton(button: .left, isDown: false, normalizedX: Float(pos.x), normalizedY: Float(pos.y))
            ],
            haptic: .dragEnded
        )
    }
}

private extension TrackpadGestureEngine {
    mutating func updateModeOnTouchDown(samples: [TrackpadTouchSample], at timestamp: TimeInterval) {
        let count = activeTouches.count
        switch mode {
        case .idle:
            mode = initialMode(touchCount: count, firstSample: samples.first, at: timestamp)
        case .singleFingerCandidate:
            if count == 2 {
                mode = .twoFingerCandidate(startCentroid: currentCentroid(), startTime: timestamp)
            } else if count >= 3 {
                mode = .threeFingerPending(startCentroid: currentCentroid())
            }
        case let .holdCueArmed(cue) where cue.dragTouchID == nil:
            if let second = samples.first(where: { $0.id != cue.anchorTouchID }) {
                mode = .holdCueArmed(
                    HoldCueState(anchorTouchID: cue.anchorTouchID, anchorStart: cue.anchorStart, dragTouchID: second.id)
                )
            }
        case .twoFingerCandidate where count >= 3:
            mode = .threeFingerPending(startCentroid: currentCentroid())
        case .singleFingerMove, .holdCueArmed, .dragging, .twoFingerCandidate,
             .twoFingerScroll, .threeFingerPending, .threeFingerCommitted:
            break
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
            return .twoFingerCandidate(startCentroid: currentCentroid(), startTime: timestamp)
        }
        if touchCount >= 3 {
            return .threeFingerPending(startCentroid: currentCentroid())
        }
        return .idle
    }

    mutating func handleMoveForCurrentMode(
        samples: [TrackpadTouchSample],
        previousTouches: [Int: CGPoint],
        previousCentroid: CGPoint,
        surfaceSize: CGSize,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        switch mode {
        case let .singleFingerCandidate(touchID, startPoint, _):
            handleSingleCandidateMove(
                touchID: touchID,
                startPoint: startPoint,
                previousTouches: previousTouches,
                surfaceSize: surfaceSize,
                cursor: &cursor
            )
        case .singleFingerMove:
            handleRelativeMove(
                samples: samples,
                previousTouches: previousTouches,
                surfaceSize: surfaceSize,
                cursor: &cursor
            )
        case let .holdCueArmed(cue):
            handleHoldCueMove(
                cue: cue,
                previousTouches: previousTouches,
                surfaceSize: surfaceSize,
                cursor: &cursor
            )
        case let .dragging(_, dragTouchID):
            handleDragMove(
                dragTouchID: dragTouchID,
                previousTouches: previousTouches,
                surfaceSize: surfaceSize,
                cursor: &cursor
            )
        case let .twoFingerCandidate(startCentroid, _):
            handleTwoFingerCandidateMove(startCentroid: startCentroid, previousCentroid: previousCentroid)
        case .twoFingerScroll:
            emitScroll(dx: currentCentroid().x - previousCentroid.x, dy: currentCentroid().y - previousCentroid.y)
        case let .threeFingerPending(startCentroid):
            handleThreeFingerMove(startCentroid: startCentroid)
        case .idle, .threeFingerCommitted:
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
        startCentroid: CGPoint,
        previousCentroid: CGPoint
    ) -> TrackpadGestureOutput {
        guard activeTouches.count >= 2 else {
            return .empty
        }
        let nextCentroid = currentCentroid()
        guard Self.distance(from: startCentroid, to: nextCentroid) > Self.twoFingerTapMaxDriftPoints else {
            return .empty
        }
        mode = .twoFingerScroll
        return emitScroll(dx: nextCentroid.x - previousCentroid.x, dy: nextCentroid.y - previousCentroid.y)
    }

    mutating func handleThreeFingerMove(startCentroid: CGPoint) -> TrackpadGestureOutput {
        guard activeTouches.count >= 3,
              let action = Self.detectThreeFingerSwipe(from: startCentroid, to: currentCentroid())
        else {
            return .empty
        }
        mode = .threeFingerCommitted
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
        case let .twoFingerCandidate(_, startTime):
            guard activeTouches.isEmpty else {
                return .empty
            }
            mode = .idle
            if timestamp - startTime <= Self.twoFingerTapMaxDurationSeconds {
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
        case .twoFingerScroll, .threeFingerPending, .singleFingerMove, .threeFingerCommitted, .idle:
            if activeTouches.count < minimumContacts(for: mode) {
                mode = .idle
                cursor.resetCueAndDrag()
            }
            return .empty
        }
    }

    func minimumContacts(for currentMode: Mode) -> Int {
        switch currentMode {
        case .twoFingerScroll:
            2
        case .threeFingerPending:
            3
        default:
            1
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

    func emitScroll(dx: CGFloat, dy: CGFloat) -> TrackpadGestureOutput {
        TrackpadGestureOutput(events: [.scroll(deltaX: Float(dx), deltaY: Float(dy), isPrecise: true)], haptic: nil)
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

    static func distance(from start: CGPoint, to end: CGPoint) -> CGFloat {
        hypot(end.x - start.x, end.y - start.y)
    }

    static func detectThreeFingerSwipe(from start: CGPoint, to end: CGPoint) -> SystemAction? {
        let dx = end.x - start.x
        let dy = end.y - start.y
        if abs(dx) >= abs(dy), abs(dx) >= threeFingerSwipeThresholdPoints {
            return dx < 0 ? .spaceRight : .spaceLeft
        }
        if abs(dy) > abs(dx), abs(dy) >= threeFingerSwipeThresholdPoints {
            return dy < 0 ? .missionControl : .appSwitcher
        }
        return nil
    }
}
