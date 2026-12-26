import CoreGraphics
import CoreProtocol
import Foundation

extension DirectPictureTouchEngine {
    static let holdSeconds: TimeInterval = 0.5
    static let lateSwitchSeconds: TimeInterval = 0.5
    static let menuQuestionSeconds: TimeInterval = 0.5

    var nextDeadline: TimeInterval? {
        contentTouch?.deadline
    }

    var hold: PictureHold? {
        contentTouch?.hold
    }

    private var contentTouch: ContentTouch? {
        if case let .content(touch) = mode { touch } else { nil }
    }

    mutating func beginContent(
        _ sample: TrackpadTouchSample,
        at time: TimeInterval,
        containerSize: CGSize,
        cursor: PredictedCursorState
    ) -> TrackpadGestureOutput {
        let viewport = Viewport(containerSize: containerSize, videoSize: start.videoSize)
        let picture = cursor.shownPictureRect(videoSize: start.videoSize, in: containerSize)
        let isOnPicture = picture.contains(sample.location)
        let target = cursor.normalizedPoint(for: sample.location, in: containerSize, videoSize: start.videoSize)
        scrollVelocityTracker.reset(at: time)
        mode = .content(ContentTouch(
            touchID: sample.id,
            startPoint: sample.location,
            target: target,
            startTime: time,
            viewport: viewport,
            start: start,
            isOnPicture: isOnPicture,
            point: sample.location
        ))
        let question = isOnPicture ? KindQuestion(number: start.number, point: target) : nil
        return TrackpadGestureOutput(events: [], question: question)
    }

    mutating func advance(
        to time: TimeInterval,
        isLeftFree: Bool = true,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard var touch = contentTouch, let deadline = touch.deadline, time >= deadline else {
            return .empty
        }
        guard case .landed = touch.stage else {
            return startScroll(touch, cursor: &cursor)
        }
        guard touch.kind == .text else {
            touch.stage = .held(at: touch.point)
            mode = .content(touch)
            return .empty
        }
        return startSelection(touch, isLeftFree: isLeftFree, cursor: &cursor)
    }

    mutating func answer(
        _ kind: PointKind,
        number: UInt32,
        at time: TimeInterval,
        isLeftFree: Bool = true,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let due = advance(to: time, isLeftFree: isLeftFree, cursor: &cursor)
        if let menuQuestion, menuQuestion.number == number {
            guard kind != .unknown else {
                return due
            }
            self.menuQuestion = nil
            guard kind == .selected, time <= menuQuestion.end, isLeftFree else {
                return due
            }
            return due.followed(by: click(.right, at: menuQuestion.target, cursor: &cursor))
        }
        guard var touch = contentTouch, touch.start.number == number, (touch.kind ?? .unknown) == .unknown else {
            return due
        }
        touch.kind = kind
        mode = .content(touch)
        return due.followed(by: useAnswer(for: touch, at: time, isLeftFree: isLeftFree, cursor: &cursor))
    }

    mutating func moveContent(
        _ moved: ContentTouch,
        at time: TimeInterval,
        isLeftFree: Bool,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard let point = activeTouches[moved.touchID] else {
            return .empty
        }
        var touch = moved
        touch.point = point
        mode = .content(touch)
        switch touch.stage {
        case .landed:
            scrollVelocityTracker.record(dx: point.x - moved.point.x, dy: point.y - moved.point.y, at: time)
            guard Self.distance(from: touch.startPoint, to: point) > Self.dragActivationDriftPoints else {
                return .empty
            }
            guard touch.isOnPicture else {
                mode = .suppressed
                return .empty
            }
            touch.stage = .waiting(from: touch.slideOrigin)
            mode = .content(touch)
            return decide(touch, at: time, isLeftFree: isLeftFree, cursor: &cursor)
        case .waiting:
            scrollVelocityTracker.record(dx: point.x - moved.point.x, dy: point.y - moved.point.y, at: time)
            return .empty
        case let .scrolling(from):
            scrollVelocityTracker.record(dx: point.x - moved.point.x, dy: point.y - moved.point.y, at: time)
            touch.stage = .scrolling(from: point)
            mode = .content(touch)
            let step = scrollSteps.next(dx: point.x - from.x, dy: point.y - from.y)
            return step == (0, 0) ? .empty : scrollOutput(step, .changed)
        case let .held(place):
            guard Self.distance(from: place, to: point) > Self.dragActivationDriftPoints else {
                return .empty
            }
            return press(touch, at: time, isLeftFree: isLeftFree, cursor: &cursor)
        case let .selecting(place, hasSlid):
            guard hasSlid || Self.distance(from: place, to: point) > Self.dragActivationDriftPoints else {
                return .empty
            }
            touch.stage = .selecting(at: place, hasSlid: true)
            mode = .content(touch)
            return TrackpadGestureOutput(events: [
                .moved(to: mapAndApply(point, viewport: touch.viewport, cursor: &cursor))
            ])
        }
    }

    mutating func addFinger(
        to touch: ContentTouch,
        count: Int,
        at time: TimeInterval,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        switch touch.stage {
        case .landed:
            let isLate = time - touch.startTime > Self.twoFingerTapMaxDurationSeconds
            promoteSingleCandidateOnTouchDown(count: count, at: time, tapDisqualified: isLate)
        case .waiting, .held:
            promoteSingleCandidateOnTouchDown(count: count, at: time, tapDisqualified: true)
        case .scrolling where count >= 3:
            scrollVelocityTracker.reset()
            mode = .swipePending(fingerCount: count, startCentroid: currentCentroid())
            return scrollOutput((0, 0), .cancelled)
        case .selecting(_, hasSlid: false):
            promoteSingleCandidateOnTouchDown(count: count, at: time, tapDisqualified: true)
            cursor.isDragging = false
            return TrackpadGestureOutput(events: [.left(isDown: false, at: cursor.normalizedPosition)])
        case .scrolling, .selecting:
            break
        }
        return .empty
    }

    mutating func settleContent(
        _ endedSamples: [TrackpadTouchSample],
        at time: TimeInterval,
        isLeftFree: Bool,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let due = advance(to: time, isLeftFree: isLeftFree, cursor: &cursor)
        guard let touch = contentTouch,
              let last = endedSamples.first(where: { $0.id == touch.touchID }),
              last.location != touch.point
        else {
            return due
        }
        activeTouches[touch.touchID] = last.location
        return due.followed(by: moveContent(touch, at: time, isLeftFree: isLeftFree, cursor: &cursor))
    }

    mutating func finishContent(
        _ touch: ContentTouch,
        at time: TimeInterval,
        isLeftFree: Bool,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard activeTouches[touch.touchID] == nil else {
            return .empty
        }
        let next: Mode = activeTouches.isEmpty ? .idle : .suppressed
        defer { mode = next }
        switch touch.stage {
        case .landed:
            guard isLeftFree, !touch.start.stopsCoast, activeTouches.isEmpty,
                  time - touch.startTime < Self.holdSeconds
            else {
                return .empty
            }
            let candidate = SingleFingerCandidateState(
                touchID: touch.touchID,
                startPoint: touch.startPoint,
                startTime: touch.startTime
            )
            return click(.left, at: tapPosition(for: candidate, target: touch.target), cursor: &cursor)
        case .waiting:
            return startScroll(touch, cursor: &cursor).followed(by: endScroll(at: time))
        case .scrolling:
            return endScroll(at: time)
        case .held:
            return isLeftFree ? click(.right, at: touch.target, cursor: &cursor) : .empty
        case let .selecting(_, hasSlid):
            cursor.isDragging = false
            let release = TrackpadGestureOutput(events: [.left(isDown: false, at: cursor.normalizedPosition)])
            guard hasSlid else {
                return release.followed(by: click(.right, at: touch.target, cursor: &cursor))
            }
            let question = KindQuestion(number: touch.start.number + 1, point: touch.target)
            menuQuestion = MenuQuestion(
                number: question.number,
                target: question.point,
                end: time + Self.menuQuestionSeconds
            )
            return release.followed(by: TrackpadGestureOutput(events: [], question: question))
        }
    }

    private mutating func useAnswer(
        for touch: ContentTouch,
        at time: TimeInterval,
        isLeftFree: Bool,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        switch touch.stage {
        case .landed, .selecting:
            return .empty
        case .waiting:
            return decide(touch, at: time, isLeftFree: isLeftFree, cursor: &cursor)
        case .scrolling:
            guard touch.kind == .handle, time - touch.startTime <= Self.lateSwitchSeconds, isLeftFree else {
                return .empty
            }
            return scrollOutput((0, 0), .cancelled)
                .followed(by: press(touch, at: time, isLeftFree: isLeftFree, cursor: &cursor))
        case .held:
            return touch.kind == .text
                ? startSelection(touch, isLeftFree: isLeftFree, cursor: &cursor) : .empty
        }
    }

    private mutating func decide(
        _ touch: ContentTouch,
        at time: TimeInterval,
        isLeftFree: Bool,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard let movesTheThing = touch.movesTheThing else {
            let isOver = time - touch.startTime >= touch.start.waitLimit
            return isOver ? startScroll(touch, cursor: &cursor) : .empty
        }
        return movesTheThing
            ? press(touch, at: time, isLeftFree: isLeftFree, cursor: &cursor)
            : startScroll(touch, cursor: &cursor)
    }

    private mutating func startScroll(
        _ waiting: ContentTouch,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard case let .waiting(from) = waiting.stage else {
            return .empty
        }
        var touch = waiting
        touch.stage = .scrolling(from: touch.point)
        mode = .content(touch)
        let step = scrollSteps.next(dx: touch.point.x - from.x, dy: touch.point.y - from.y)
        return TrackpadGestureOutput(events: [.moved(to: place(touch.target, cursor: &cursor))])
            .followed(by: scrollOutput(step, .began))
    }

    private mutating func endScroll(at time: TimeInterval) -> TrackpadGestureOutput {
        let velocity = scrollVelocityTracker.velocity(at: time)
        scrollVelocityTracker.reset()
        return scrollOutput((0, 0), .ended).followed(by: TrackpadGestureOutput(
            events: [],
            momentumCoast: ScrollMomentumCoast(
                velocityX: velocity.dx,
                velocityY: velocity.dy,
                steps: scrollSteps
            )
        ))
    }

    private mutating func startSelection(
        _ held: ContentTouch,
        isLeftFree: Bool,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard isLeftFree else {
            mode = .suppressed
            return .empty
        }
        var touch = held
        touch.stage = .selecting(at: touch.point, hasSlid: false)
        mode = .content(touch)
        cursor.isDragging = true
        let target = place(touch.target, cursor: &cursor)
        return TrackpadGestureOutput(
            events: [
                .moved(to: target),
                .left(isDown: true, at: target),
                .left(isDown: false, at: target),
                .left(isDown: true, at: target)
            ],
            startsNewClick: true
        )
    }

    private mutating func press(
        _ touch: ContentTouch,
        at time: TimeInterval,
        isLeftFree: Bool,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        guard isLeftFree else {
            mode = .suppressed
            return .empty
        }
        mode = .dragging(touchID: touch.touchID, startedAt: time)
        cursor.isDragging = true
        let target = place(touch.target, cursor: &cursor)
        let point = mapAndApply(touch.point, viewport: touch.viewport, cursor: &cursor)
        return TrackpadGestureOutput(
            events: [.moved(to: target), .left(isDown: true, at: target), .moved(to: point)],
            startsNewClick: true
        )
    }

    private func click(
        _ button: MouseButton,
        at target: CGPoint,
        cursor: inout PredictedCursorState
    ) -> TrackpadGestureOutput {
        let point = place(target, cursor: &cursor)
        return TrackpadGestureOutput(events: [
            .moved(to: point),
            .pressed(button, isDown: true, at: point),
            .pressed(button, isDown: false, at: point)
        ])
    }

    private func place(_ target: CGPoint, cursor: inout PredictedCursorState) -> CGPoint {
        cursor.applyAbsolutePosition(normalizedX: target.x, normalizedY: target.y, isFromMouse: false)
    }

    private func scrollOutput(_ step: (x: Float, y: Float), _ phase: ScrollPhase) -> TrackpadGestureOutput {
        TrackpadGestureOutput(events: [
            .scroll(deltaX: step.x, deltaY: step.y, isPrecise: true, phase: .active(phase))
        ])
    }
}

private extension InputEvent {
    static func moved(to point: CGPoint) -> Self {
        .pointerMove(normalizedX: Float(point.x), normalizedY: Float(point.y))
    }

    static func left(isDown: Bool, at point: CGPoint) -> Self {
        .pressed(.left, isDown: isDown, at: point)
    }

    static func pressed(_ button: MouseButton, isDown: Bool, at point: CGPoint) -> Self {
        .pointerButton(button: button, isDown: isDown, normalizedX: Float(point.x), normalizedY: Float(point.y))
    }
}
