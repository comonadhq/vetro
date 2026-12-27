import AccessibilityReader
import CoreGraphics
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

extension HostSessionController {
    func handleTouchControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        guard case let .touch(touch) = message else {
            return false
        }
        switch touch {
        case .newClick:
            await inputEngine.forgetLastClick(sessionID: sessionID)
        case let .kindQuestion(question):
            productivity.pointKindTask?.cancel()
            productivity.pointKindWork.run { [weak self] in
                let answer = Task<Void, Never> { @MainActor [weak self] in
                    await self?.answer(question, sessionID: sessionID, on: host)
                }
                self?.productivity.pointKindTask = answer
                await answer.value
            }
        case .kindAnswer:
            break
        }
        return true
    }

    private func answer(_ question: PointQuestion, sessionID: UUID, on host: HostSessionArbiter) async {
        guard currentInputBlock == nil,
              let place = await inputEngine.place(of: question, sessionID: sessionID)
        else {
            return
        }
        let target = PointTarget(
            point: CGPoint(x: place.point.x, y: place.point.y),
            shownWindowOwner: place.shownWindowOwner,
            isShown: place.isShown
        )
        guard let kind = await productivity.pointKindReader.kind(of: target) else {
            return
        }
        await sendKind(kind, to: question, sessionID: sessionID, on: host)
        if kind == .unknown, let better = await productivity.pointKindReader.betterKind(of: target) {
            await sendKind(better, to: question, sessionID: sessionID, on: host)
        }
    }

    private func sendKind(
        _ kind: PointKind,
        to question: PointQuestion,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        let authorization = makeLiveMenuSendAuthorization()
        guard await inputEngine.place(of: question, sessionID: sessionID) != nil,
              !Task.isCancelled,
              authorization.isAuthorized(),
              let answer = Self.frame(of: kind, for: question),
              let noAnswer = Self.frame(of: .unknown, for: question)
        else {
            return
        }
        _ = try? await host.sendSelectedFrame(
            primary: answer,
            fallback: noAnswer,
            forSession: sessionID,
            authorization: authorization
        )
    }

    private static func frame(of kind: PointKind, for question: PointQuestion) -> WireFrame? {
        try? WireFrame(
            channel: .control,
            payload: ControlMessage.touch(.kindAnswer(number: question.number, kind)).encode()
        )
    }
}
