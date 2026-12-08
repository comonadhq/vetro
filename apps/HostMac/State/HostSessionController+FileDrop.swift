import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func handleIncomingBulkFrame(_ frame: BulkFrame, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        let authority: FileWriteAuthority = if activeSessionWelcomeSent, !isViewOnly, !isForcedViewOnly {
            .interactive(sessionID: sessionID)
        } else {
            .blocked
        }
        let receiver = ensureFileReceiver(on: host)
        await receiver.receive(frame, sessionID: sessionID, authority: authority)
    }

    func abortActiveFileTransfer(
        forSession sessionID: UUID?,
        failure: FileTransferFailure,
        notifyClient: Bool
    ) async {
        guard let receiver = productivity.fileReceiver else {
            return
        }
        await receiver.revoke(sessionID: sessionID, failure: failure, notifyClient: notifyClient)
    }

    func stopProductivity(forSession sessionID: UUID?) async {
        await stopHostAudio(forSession: sessionID)
        await abortActiveFileTransfer(forSession: sessionID, failure: .disconnected, notifyClient: false)
    }

    private func ensureFileReceiver(on host: HostSessionArbiter) -> HostFileReceiver {
        if let existing = productivity.fileReceiver {
            return existing
        }
        let receiver = HostFileReceiver(staging: downloadsStaging) { status, targetSessionID in
            guard let payload = try? ControlMessage.fileTransfer(status).encode(),
                  let frame = try? WireFrame(channel: .control, payload: payload)
            else {
                return
            }
            try? await host.sendFrame(frame, forSession: targetSessionID)
        }
        productivity.fileReceiver = receiver
        return receiver
    }
}
