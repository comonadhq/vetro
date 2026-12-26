import CoreProtocol
import Foundation
import NetworkAdapters

enum NewestAnswer: CaseIterable {
    case pong
    case letGo
    case simulatorState
    case microphoneListeners
}

struct WaitingAnswer {
    let sessionID: UUID
    var message: ControlMessage?
}

extension HostSessionController {
    func answerPing(timestampMs: UInt64, sessionID: UUID, on host: HostSessionArbiter) {
        sendNewest(.pong, .pong(timestampMs: timestampMs), sessionID: sessionID, on: host)
    }

    func sendNewest(
        _ answer: NewestAnswer,
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) {
        let open = waitingAnswers[answer].flatMap { $0.sessionID == sessionID ? $0 : nil }
        waitingAnswers[answer] = WaitingAnswer(sessionID: sessionID, message: message.replacing(open?.message))
        guard open == nil else {
            return
        }
        Task {
            while let newest = takeWaitingAnswer(answer, ofSession: sessionID) {
                await sendControl(newest, sessionID: sessionID, on: host)
            }
        }
    }

    private func takeWaitingAnswer(_ answer: NewestAnswer, ofSession sessionID: UUID) -> ControlMessage? {
        guard waitingAnswers[answer]?.sessionID == sessionID else {
            return nil
        }
        guard let message = waitingAnswers[answer]?.message else {
            waitingAnswers[answer] = nil
            return nil
        }
        waitingAnswers[answer]?.message = nil
        return message
    }
}

private extension ControlMessage {
    func replacing(_ waiting: Self?) -> Self {
        guard case let .device(.microphoneListeners(next)) = self,
              case let .device(.microphoneListeners(older))? = waiting, older.endsConsent
        else {
            return self
        }
        return .device(.microphoneListeners(MicrophoneListeners(
            revision: next.revision,
            endsConsent: true,
            all: next.all
        )))
    }
}
