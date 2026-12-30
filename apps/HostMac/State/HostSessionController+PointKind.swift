import AccessibilityReader
import Commander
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
            productivity.pointQuestionGeneration &+= 1
            productivity.clientTouchAnchor = nil
            await inputEngine.forgetLastClick(sessionID: sessionID)
        case let .kindQuestion(question):
            productivity.pointQuestionGeneration &+= 1
            productivity.clientTouchAnchor = nil
            let generation = productivity.pointQuestionGeneration
            productivity.pointKindTask?.cancel()
            productivity.pointKindWork.run { [weak self] in
                let answer = Task<Void, Never> { @MainActor [weak self] in
                    await self?.answer(question, sessionID: sessionID, generation: generation, on: host)
                }
                self?.productivity.pointKindTask = answer
                await answer.value
            }
        case .kindAnswer:
            break
        }
        return true
    }

    private func answer(
        _ question: PointQuestion,
        sessionID: UUID,
        generation: UInt64,
        on host: HostSessionArbiter
    ) async {
        guard currentInputBlock == nil,
              productivity.pointQuestionGeneration == generation,
              activeSessionID == sessionID,
              let place = await inputEngine.place(of: question, sessionID: sessionID)
        else {
            if productivity.pointQuestionGeneration == generation {
                productivity.clientTouchAnchor = nil
            }
            return
        }
        let target = PointTarget(
            point: CGPoint(x: place.point.x, y: place.point.y),
            shownWindowOwner: place.shownWindowOwner,
            isShown: place.isShown
        )
        guard let kind = await productivity.pointKindReader.kind(of: target) else {
            if productivity.pointQuestionGeneration == generation {
                productivity.clientTouchAnchor = nil
            }
            return
        }
        await recordClientTouchAnchor(
            place: place, kind: kind, question: question, sessionID: sessionID, generation: generation
        )
        await sendKind(kind, to: question, sessionID: sessionID, on: host)
        if kind == .unknown, let better = await productivity.pointKindReader.betterKind(of: target) {
            await recordClientTouchAnchor(
                place: place, kind: better, question: question, sessionID: sessionID, generation: generation
            )
            await sendKind(better, to: question, sessionID: sessionID, on: host)
        }
    }

    private func recordClientTouchAnchor(
        place: PointPlace,
        kind: PointKind,
        question: PointQuestion,
        sessionID: UUID,
        generation: UInt64
    ) async {
        let currentRevision = await inputEngine.shownPicture?.revision
        guard productivity.pointQuestionGeneration == generation else { return }
        guard !Task.isCancelled,
              currentInputBlock == nil,
              activeSessionID == sessionID,
              kind != .unknown,
              currentRevision == question.surfaceRevision
        else {
            productivity.clientTouchAnchor = nil
            return
        }
        let front = frontmostAppObserver.frontApp()
        guard let ownerProcessID = place.shownWindowOwner ?? front?.processID else {
            productivity.clientTouchAnchor = nil
            return
        }
        let bundleID = front?.processID == ownerProcessID ? front?.app.bundleID.value : nil
        productivity.clientTouchAnchor = .init(
            point: GroundingPoint(x: place.point.x, y: place.point.y),
            kind: kind,
            sessionID: sessionID,
            surfaceRevision: question.surfaceRevision,
            ownerProcessID: ownerProcessID,
            bundleID: bundleID,
            capturedAt: .now
        )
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
