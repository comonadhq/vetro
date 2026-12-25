import CoreProtocol
import Foundation
import NetworkAdapters

struct WaitingPong {
    let sessionID: UUID
    var timestampMs: UInt64?
}

extension HostSessionController {
    func answerPing(timestampMs: UInt64, sessionID: UUID, on host: HostSessionArbiter) {
        let isAnswering = waitingPong?.sessionID == sessionID
        waitingPong = WaitingPong(sessionID: sessionID, timestampMs: timestampMs)
        guard !isAnswering else {
            return
        }
        Task {
            while let newest = takeWaitingPong(ofSession: sessionID) {
                await sendControl(.pong(timestampMs: newest), sessionID: sessionID, on: host)
            }
        }
    }

    private func takeWaitingPong(ofSession sessionID: UUID) -> UInt64? {
        guard waitingPong?.sessionID == sessionID else {
            return nil
        }
        guard let timestampMs = waitingPong?.timestampMs else {
            waitingPong = nil
            return nil
        }
        waitingPong?.timestampMs = nil
        return timestampMs
    }
}
