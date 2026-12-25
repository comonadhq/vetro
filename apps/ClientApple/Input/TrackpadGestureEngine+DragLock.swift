import CoreGraphics
import CoreProtocol
import Foundation

enum DragLockCue: Equatable, Sendable {
    case none
    case ready
    case locked
}

extension TrackpadGestureEngine {
    enum ButtonHold: Equatable, Sendable {
        case none
        case key
        case lockReady
        case locked

        var isDown: Bool {
            self == .key || self == .locked
        }

        var cue: DragLockCue {
            switch self {
            case .none, .key: .none
            case .lockReady: .ready
            case .locked: .locked
            }
        }
    }

    var nextHoldStageSeconds: TimeInterval? {
        guard activeTouches.count == 1, buttonHold == .none else {
            return nil
        }
        switch mode {
        case .singleFingerCandidate:
            return Self.holdCueDurationSeconds
        case .holdCueArmed:
            return Self.dragLockDurationSeconds - Self.holdCueDurationSeconds
        case .idle, .singleFingerMove, .dragging, .twoFingerCandidate, .twoFingerScroll, .swipePending,
             .swipeCommitted, .rested:
            return nil
        }
    }

    mutating func lockDrag(cursor: inout PredictedCursorState) -> TrackpadGestureOutput {
        guard buttonHold == .none, !isDragging, !isButtonTaken else {
            return .empty
        }
        buttonHold = .lockReady
        cursor.isHoldCueActive = false
        syncButton(to: &cursor)
        return TrackpadGestureOutput(events: [], haptic: .dragLocked)
    }

    mutating func dropLockedItem(cursor: inout PredictedCursorState) -> TrackpadGestureOutput {
        let wasLocked = buttonHold == .locked
        guard wasLocked || buttonHold == .lockReady else {
            return .empty
        }
        buttonHold = .none
        syncButton(to: &cursor)
        return TrackpadGestureOutput(
            events: wasLocked ? buttonOutput(isDown: false, cursor: cursor).events : [],
            haptic: .dragEnded
        )
    }

    mutating func lockDragAfterHold(
        _ cue: HoldCueState,
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard cue.dragTouchID == nil,
              activeTouches.count == 1,
              timestamp - cue.startTime >= Self.dragLockDurationSeconds
        else {
            return .empty
        }
        return lockDrag(cursor: &cursor)
    }

    mutating func pressLockedButton(
        before samples: [TrackpadTouchSample],
        cursor: inout PredictedCursorState
    ) -> [InputEvent] {
        let start: CGPoint? = switch mode {
        case let .singleFingerCandidate(_, startPoint, _): startPoint
        case let .holdCueArmed(cue): cue.anchorStart
        case .singleFingerMove: samples.first.flatMap { activeTouches[$0.id] }
        case .idle, .dragging, .twoFingerCandidate, .twoFingerScroll, .swipePending, .swipeCommitted, .rested: nil
        }
        guard buttonHold == .lockReady, let start, let next = samples.first?.location,
              mode == .singleFingerMove || Self.distance(from: start, to: next) > Self.tapMaxDriftPoints
        else {
            return []
        }
        buttonHold = .locked
        syncButton(to: &cursor)
        return buttonOutput(isDown: true, cursor: cursor).events
    }

    mutating func endDragLock(
        endedSamples: [TrackpadTouchSample],
        at timestamp: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput? {
        guard buttonHold == .locked || buttonHold == .lockReady,
              activeTouches.isEmpty,
              case let .singleFingerCandidate(touchID, startPoint, startTime) = mode,
              let end = endedSamples.first(where: { $0.id == touchID }),
              timestamp - startTime <= Self.singleTapMaxDurationSeconds,
              Self.distance(from: startPoint, to: end.location) <= Self.tapMaxDriftPoints
        else {
            return nil
        }
        mode = .idle
        return dropLockedItem(cursor: &cursor)
    }

    func syncButton(to cursor: inout PredictedCursorState) {
        cursor.isDragging = isDragging || buttonHold.isDown
        cursor.dragLock = buttonHold.cue
    }
}
