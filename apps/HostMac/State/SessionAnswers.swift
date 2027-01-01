import CoreProtocol
import Foundation
import NetworkAdapters

@MainActor
final class SessionAnswers {
    var macIconSession: UUID?
    let icons = NewestWork()
    let companion = NewestWork()
    let pongs = NewestWork()
    let lifts = NewestWork()
    let simulatorStates = NewestWork()
    let microphoneLists = NewestWork()
    let fieldLeaves = NewestWork()
    let askReadiness = NewestWork()
    var consentEndsAt: UInt32?

    nonisolated init() {}
}

extension HostSessionController {
    func sendNewest(
        _ message: ControlMessage,
        of kind: KeyPath<SessionAnswers, NewestWork>,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) {
        answers[keyPath: kind].run { [weak self] in
            await self?.sendControl(message, sessionID: sessionID, on: host)
        }
    }

    func sendNewestListeners(_ list: MicrophoneListeners, sessionID: UUID, on host: HostSessionArbiter) {
        let answers = answers
        if list.endsConsent {
            answers.consentEndsAt = list.revision
        }
        answers.microphoneLists.run { [weak self] in
            let endsConsent = answers.consentEndsAt.map { $0 <= list.revision } ?? false
            if endsConsent {
                answers.consentEndsAt = nil
            }
            let newest = MicrophoneListeners(revision: list.revision, endsConsent: endsConsent, all: list.all)
            let noNames = MicrophoneListeners(revision: list.revision, endsConsent: true, all: [])
            await self?.sendNames(
                .device(.microphoneListeners(newest)),
                whenBlocked: .device(.microphoneListeners(noNames)),
                sessionID: sessionID,
                on: host
            )
        }
    }
}
