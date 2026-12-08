import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    private static let maxPendingBulkDispatchFrames = 16

    func handleIncomingBulkFrame(_ frame: BulkFrame, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        if productivity.bulkQueue.count >= Self.maxPendingBulkDispatchFrames {
            clearPendingBulkQueue()
            await abortActiveFileTransfer(forSession: sessionID, failure: .protocolViolation, notifyClient: true)
            return
        }
        productivity.bulkQueue.append(PendingBulkDispatch(frame: frame, sessionID: sessionID, host: host))
        ensureBulkDispatchLoopRunning()
    }

    func revokeActiveFileCommitAuthoritySynchronously() {
        clearPendingBulkQueue()
        productivity.fileReceiver?.revokeActiveCommitSynchronously()
    }

    func abortActiveFileTransfer(
        forSession sessionID: UUID?,
        failure: FileTransferFailure,
        notifyClient: Bool
    ) async {
        revokeActiveFileCommitAuthoritySynchronously()
        guard let receiver = productivity.fileReceiver else {
            return
        }
        await receiver.revoke(sessionID: sessionID, failure: failure, notifyClient: notifyClient)
    }

    func stopProductivity(forSession sessionID: UUID?) async {
        await stopHostAudio(forSession: sessionID)
        await abortActiveFileTransfer(forSession: sessionID, failure: .disconnected, notifyClient: false)
    }

    private func clearPendingBulkQueue() {
        productivity.bulkQueueEpoch &+= 1
        productivity.bulkQueue.removeAll()
    }

    private func ensureBulkDispatchLoopRunning() {
        guard productivity.bulkDispatchTask == nil else {
            return
        }
        productivity.bulkDispatchTask = Task { @MainActor [weak self] in
            await self?.drainBulkDispatchQueue()
        }
    }

    private func drainBulkDispatchQueue() async {
        defer { productivity.bulkDispatchTask = nil }
        while !Task.isCancelled, !productivity.bulkQueue.isEmpty {
            let item = productivity.bulkQueue.removeFirst()
            let epoch = productivity.bulkQueueEpoch
            guard isHosting, activeSessionID == item.sessionID else {
                continue
            }
            let authority: FileWriteAuthority = if activeSessionWelcomeSent, !isViewOnly, !isForcedViewOnly {
                .interactive(sessionID: item.sessionID)
            } else {
                .blocked
            }
            let receiver = ensureFileReceiver(on: item.host)
            await receiver.receive(item.frame, sessionID: item.sessionID, authority: authority)
            if productivity.bulkQueueEpoch != epoch {
                continue
            }
        }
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
