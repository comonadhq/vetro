import CoreProtocol
import Foundation
import NetworkAdapters

struct DetachedFileWriteGrant {
    let gate: CommitAuthorityGate?
    let revokeTask: Task<Void, Never>?
}

extension HostSessionController {
    private static let maxPendingBulkDispatchFrames = 16

    func handleIncomingBulkFrame(_ frame: BulkFrame, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        if productivity.bulkQueue.count >= Self.maxPendingBulkDispatchFrames {
            await abortActiveFileTransfer(forSession: sessionID, failure: .protocolViolation, notifyClient: true)
            return
        }
        productivity.bulkQueue.append(PendingBulkDispatch(frame: frame, sessionID: sessionID, host: host))
        ensureBulkDispatchLoopRunning()
    }

    func refreshFileWriteAuthorityGate() {
        guard isHosting,
              let sessionID = activeSessionID,
              activeSessionWelcomeSent,
              !isViewOnly,
              !isForcedViewOnly
        else {
            _ = detachAndBeginRevokingFileWriteGrant()
            return
        }
        if let existing = productivity.fileWriteAuthorityGate, existing.sessionID == sessionID,
           !existing.gate.isRevoked {
            return
        }
        _ = detachAndBeginRevokingFileWriteGrant()
        productivity.fileWriteAuthorityGate = (sessionID, CommitAuthorityGate())
    }

    @discardableResult
    func detachAndBeginRevokingFileWriteGrant(forSession sessionID: UUID? = nil) -> DetachedFileWriteGrant {
        let detachedGate: CommitAuthorityGate?
        if let current = productivity.fileWriteAuthorityGate,
           sessionID == nil || current.sessionID == sessionID {
            detachedGate = current.gate
            productivity.fileWriteAuthorityGate = nil
        } else {
            detachedGate = nil
        }
        detachedGate?.markRevokedSynchronously()
        clearPendingBulkQueue(forSession: sessionID)
        let receiver = productivity.fileReceiver
        let revokeTask: Task<Void, Never>? = if detachedGate != nil || sessionID == nil {
            Task.detached(priority: .userInitiated) {
                detachedGate?.revoke()
                if let detachedGate {
                    receiver?.revokeActiveCommitSynchronously(matching: detachedGate)
                } else if sessionID == nil {
                    receiver?.revokeActiveCommitSynchronously()
                }
            }
        } else {
            nil
        }
        return DetachedFileWriteGrant(gate: detachedGate, revokeTask: revokeTask)
    }

    func abortActiveFileTransfer(
        forSession sessionID: UUID?,
        failure: FileTransferFailure,
        notifyClient: Bool
    ) async {
        let targetGrant = detachAndBeginRevokingFileWriteGrant(forSession: sessionID)
        await finishRevokedFileTransfer(
            forSession: sessionID,
            failure: failure,
            notifyClient: notifyClient,
            revokedGrant: targetGrant
        )
    }

    func finishRevokedFileTransfer(
        forSession sessionID: UUID?,
        failure: FileTransferFailure,
        notifyClient: Bool,
        revokedGrant: DetachedFileWriteGrant?
    ) async {
        await revokedGrant?.revokeTask?.value
        guard let receiver = productivity.fileReceiver else {
            return
        }
        await receiver.revoke(
            sessionID: sessionID,
            failure: failure,
            notifyClient: notifyClient,
            expectedGate: revokedGrant?.gate
        )
    }

    func stopProductivity(forSession sessionID: UUID?, revokedGrant: DetachedFileWriteGrant? = nil) async {
        let targetGrant = revokedGrant ?? detachAndBeginRevokingFileWriteGrant(forSession: sessionID)
        await targetGrant.revokeTask?.value
        await stopHostAudio(forSession: sessionID)
        await finishRevokedFileTransfer(
            forSession: sessionID,
            failure: .disconnected,
            notifyClient: false,
            revokedGrant: targetGrant
        )
    }

    private func clearPendingBulkQueue(forSession sessionID: UUID? = nil) {
        if let sessionID {
            productivity.bulkQueue.removeAll { $0.sessionID == sessionID }
        } else {
            productivity.bulkQueue.removeAll()
        }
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
            guard isHosting, activeSessionID == item.sessionID else {
                continue
            }
            let matchedGate: CommitAuthorityGate? = if activeSessionWelcomeSent,
                                                       !isViewOnly,
                                                       !isForcedViewOnly,
                                                       let current = productivity.fileWriteAuthorityGate,
                                                       current.sessionID == item.sessionID,
                                                       !current.gate.isRevoked {
                current.gate
            } else {
                nil
            }
            let authority: FileWriteAuthority = matchedGate != nil ? .interactive(sessionID: item.sessionID) : .blocked
            let receiver = ensureFileReceiver(on: item.host)
            await receiver.receive(item.frame, sessionID: item.sessionID, authority: authority, commitGate: matchedGate)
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
