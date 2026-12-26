import CoreProtocol
import Observation
import UIKit

struct PictureTouchSequence: Equatable, Sendable {
    let number: UInt32
    let point: CGPoint
    let surfaceRevision: UInt64
    let sessionToken: UUID
}

@MainActor
@Observable
final class PictureTouchRuntime {
    static let longestWait: TimeInterval = 0.05

    private static let fastCoastSpeed = 100.0
    private static let coastMemorySeconds: TimeInterval = 0.2
    private static let scrollMemorySeconds: TimeInterval = 1
    private static let scrollMemoryReach: CGFloat = 44

    fileprivate(set) var hold: PictureHold?
    @ObservationIgnored var sequence: PictureTouchSequence?
    @ObservationIgnored var deadline: TimeInterval?
    @ObservationIgnored var deadlineTask: Task<Void, Never>?
    @ObservationIgnored var now: @MainActor () -> TimeInterval = { CACurrentMediaTime() }
    @ObservationIgnored var isVoiceOverOn: @MainActor () -> Bool = { UIAccessibility.isVoiceOverRunning }
    @ObservationIgnored var waitUntil: @MainActor (TimeInterval) async throws -> Void = { deadline in
        try await Task.sleep(for: .seconds(deadline - CACurrentMediaTime()))
    }

    @ObservationIgnored private var lastNumber: UInt32 = 0
    @ObservationIgnored private var openQuestion: (number: UInt32, askedAt: TimeInterval)?
    @ObservationIgnored private var lastAnswerSeconds: TimeInterval = 0
    @ObservationIgnored private var lastFastCoast = -TimeInterval.infinity
    @ObservationIgnored private var lastScroll: (point: CGPoint, end: TimeInterval)?

    func nextNumber() -> UInt32 {
        lastNumber = lastNumber > .max - 4 ? 2 : lastNumber + 2
        return lastNumber
    }

    func noteQuestion(_ number: UInt32, at time: TimeInterval) {
        openQuestion = (number, time)
    }

    func noteAnswer(_ number: UInt32, at time: TimeInterval) {
        guard let openQuestion, openQuestion.number == number else {
            return
        }
        lastAnswerSeconds = time - openQuestion.askedAt
        self.openQuestion = nil
    }

    func waitLimit(at time: TimeInterval) -> TimeInterval {
        if let openQuestion, time - openQuestion.askedAt > Self.longestWait {
            lastAnswerSeconds = time - openQuestion.askedAt
        }
        openQuestion = nil
        return lastAnswerSeconds > Self.longestWait ? 0 : Self.longestWait
    }

    func noteCoast(velocityX: Double, velocityY: Double, at time: TimeInterval) {
        if hypot(velocityX, velocityY) >= Self.fastCoastSpeed {
            lastFastCoast = time
        }
        if let lastScroll, time - lastScroll.end <= Self.scrollMemorySeconds {
            self.lastScroll?.end = time
        }
    }

    func forgetCoast() {
        lastFastCoast = -.infinity
    }

    func stopsCoast(at time: TimeInterval) -> Bool {
        time - lastFastCoast <= Self.coastMemorySeconds
    }

    func noteScrollEnd(at time: TimeInterval) {
        lastScroll = sequence.map { ($0.point, time) }
    }

    func followsScroll(at point: CGPoint, time: TimeInterval) -> Bool {
        lastScroll.map { last in
            time - last.end <= Self.scrollMemorySeconds
                && hypot(point.x - last.point.x, point.y - last.point.y) <= Self.scrollMemoryReach
        } ?? false
    }

    func forgetSession() {
        openQuestion = nil
        lastAnswerSeconds = 0
        lastScroll = nil
        sequence = nil
    }
}

extension WorkspaceStore {
    var pictureTouchRules: PictureTouchRules {
        negotiatedProtocolFeatures?.contains(.touchContent) == false ? .classic : .content
    }

    var shownPictureHold: PictureHold? {
        inputBlockReason == nil ? pictureTouch.hold : nil
    }

    var isLeftButtonFree: Bool {
        !trackpadEngine.isDragging
            && !trackpadEngine.buttonHold.isDown
            && !physicalPointerTracker.heldButtons.contains(.left)
    }

    func startPictureTouch(at point: CGPoint, isPencil: Bool, in size: CGSize, time: TimeInterval) -> TouchStart {
        guard pictureTouchRules == .content,
              !isPencil,
              let surfaceRevision = readyInputSurfaceRevision
        else {
            pictureTouch.sequence = nil
            return .classic
        }
        if pictureTouch.sequence?.sessionToken != activeSessionToken {
            pictureTouch.forgetSession()
        }
        let number = pictureTouch.nextNumber()
        pictureTouch.sequence = PictureTouchSequence(
            number: number,
            point: point,
            surfaceRevision: surfaceRevision,
            sessionToken: activeSessionToken
        )
        let limit = pictureTouch.waitLimit(at: time)
        let stopsCoast = pictureTouch.stopsCoast(at: time)
        pictureTouch.forgetCoast()
        let videoSize = videoRenderer.videoSize
        return TouchStart(
            videoSize: videoSize,
            number: number,
            waitLimit: pictureTouch.isVoiceOverOn() ? 0 : limit,
            stopsCoast: stopsCoast,
            followsScroll: pictureTouch.followsScroll(at: point, time: time),
            steps: ScrollSteps(
                surface: displayFocusState.activeOutcome?.surface,
                videoSize: videoSize,
                containerSize: size,
                zoomScale: cursorState.zoomScale
            )
        )
    }

    func forwardPictureTouch(_ output: TrackpadGestureOutput, at time: TimeInterval) {
        if output.startsNewClick {
            if trackpadEngine.buttonHold == .lockReady {
                dropLockedItem()
            }
            sendTouch(.newClick)
        }
        enqueueTrackpadOutput(output, scrollSource: .directPicture)
        if output.events.contains(where: \.endsScroll) {
            pictureTouch.noteScrollEnd(at: time)
        }
        guard let question = output.question,
              let sequence = pictureTouch.sequence,
              let message = try? PointQuestion(
                  number: question.number,
                  surfaceRevision: sequence.surfaceRevision,
                  normalizedX: Float(question.point.x),
                  normalizedY: Float(question.point.y)
              )
        else {
            return
        }
        pictureTouch.noteQuestion(question.number, at: time)
        sendTouch(.kindQuestion(message))
    }

    func receiveTouch(_ message: TouchMessage) {
        if case let .kindAnswer(number, kind) = message {
            applyKindAnswer(kind, number: number)
        }
    }

    func applyKindAnswer(_ kind: PointKind, number: UInt32) {
        let time = pictureTouch.now()
        pictureTouch.noteAnswer(number, at: time)
        guard keepsPictureTouch() else {
            return
        }
        forwardPictureTouch(
            pictureTouchEngine.answer(
                kind,
                number: number,
                at: time,
                isLeftFree: isLeftButtonFree,
                cursor: &cursorState
            ),
            at: time
        )
    }

    func advancePictureTouch(to time: TimeInterval) {
        guard keepsPictureTouch() else {
            return
        }
        forwardPictureTouch(
            pictureTouchEngine.advance(to: time, isLeftFree: isLeftButtonFree, cursor: &cursorState),
            at: time
        )
    }

    func pictureTouchChanged() {
        handChanged()
        if trackpadEngine.isButtonTaken != pictureTouchEngine.isDragging {
            trackpadEngine.isButtonTaken = pictureTouchEngine.isDragging
        }
        showPictureHold(pictureTouchEngine.hold)
        followPictureDeadline()
    }

    func showPictureHold(_ hold: PictureHold?) {
        if pictureTouch.hold != hold {
            pictureTouch.hold = hold
        }
    }

    private func followPictureDeadline() {
        let deadline = pictureTouchEngine.nextDeadline
        guard pictureTouch.deadline != deadline else {
            return
        }
        pictureTouch.deadline = deadline
        pictureTouch.deadlineTask?.cancel()
        pictureTouch.deadlineTask = deadline.map { deadline in
            let waitUntil = pictureTouch.waitUntil
            return Task { [weak self] in
                try? await waitUntil(deadline)
                if !Task.isCancelled {
                    self?.advancePictureTouch(to: deadline)
                }
            }
        }
    }

    private func keepsPictureTouch() -> Bool {
        guard let sequence = pictureTouch.sequence else {
            return false
        }
        if sequence.sessionToken == activeSessionToken,
           sequence.surfaceRevision == readyInputSurfaceRevision,
           isWorkspaceFocused,
           isEffectiveInputEnabled {
            return true
        }
        pictureTouch.sequence = nil
        let ends = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState, emitScrollCancel: true)
        dispatchCancelledTouchOutput(ends, scrollSource: .directPicture)
        return false
    }

    private func sendTouch(_ message: TouchMessage) {
        guard let transport = activeTransport,
              let payload = try? ControlMessage.touch(message).encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        let isWanted: @MainActor () -> Bool = { [weak self] in
            self?.isWorkspaceFocused == true && self?.isEffectiveInputEnabled == true
        }
        let entry = OutboundFrameEntry.controlWhile(frame, isWanted: isWanted) { _ in }
        enqueueOrderedFrames([entry], transport: transport, token: activeSessionToken)
    }
}

private extension InputEvent {
    var endsScroll: Bool {
        if case .scroll(_, _, _, .active(.ended)) = self { true } else { false }
    }
}
