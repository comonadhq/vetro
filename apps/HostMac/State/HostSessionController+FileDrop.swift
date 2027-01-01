import CoreProtocol
import Foundation
import NetworkAdapters
import VirtualDisplayRuntime

struct DetachedFileWriteGrant {
    let gate: CommitAuthorityGate?
    let revokeTask: Task<Void, Never>?
}

struct StoppedHostingSnapshot {
    let epoch: UInt64
    let sessionID: UUID?
    let grant: DetachedFileWriteGrant
}

extension HostSessionController {
    private static let maxPendingBulkDispatchFrames = 16

    func handleIncomingBulkFrame(_ frame: BulkFrame, sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting, activeSessionID == sessionID else {
            return
        }
        if productivity.bulkQueue.count >= Self.maxPendingBulkDispatchFrames {
            let revokedGrant = detachAndBeginRevokingFileWriteGrant(forSession: sessionID)
            refreshFileWriteAuthorityGate()
            await finishRevokedFileTransfer(
                forSession: sessionID,
                failure: .protocolViolation,
                notifyClient: true,
                revokedGrant: revokedGrant
            )
            return
        }
        productivity.bulkQueue.append(PendingBulkDispatch(frame: frame, sessionID: sessionID, host: host))
        ensureBulkDispatchLoopRunning()
    }

    func refreshFileWriteAuthorityGate() {
        guard isHosting,
              let sessionID = activeSessionID,
              activeSessionWelcomeSent,
              !isRemoteControlBlocked
        else {
            _ = detachAndBeginRevokingFileWriteGrant()
            return
        }
        if let existing = productivity.fileWriteAuthorityGate, existing.sessionID == sessionID,
           !existing.gate.isRevoked {
            return
        }
        if productivity.fileWriteAuthorityGate != nil {
            _ = detachAndBeginRevokingFileWriteGrant()
        }
        let checker = accessibilityChecker
        productivity.fileWriteAuthorityGate = (
            sessionID,
            CommitAuthorityGate { checker.isAccessibilityTrusted() }
        )
    }

    @discardableResult
    func detachAndBeginRevokingFileWriteGrant(
        forSession sessionID: UUID? = nil,
        as refusal: FileTransferFailure = .viewOnly
    ) -> DetachedFileWriteGrant {
        let detachedGate: CommitAuthorityGate?
        if let current = productivity.fileWriteAuthorityGate,
           sessionID == nil || current.sessionID == sessionID {
            detachedGate = current.gate
            productivity.fileWriteAuthorityGate = nil
        } else {
            detachedGate = nil
        }
        detachedGate?.markRevokedSynchronously(as: refusal)
        clearPendingBulkQueue(forSession: sessionID)
        let receivers = bulkReceivers
        let revokeTask: Task<Void, Never>? = detachedGate.map { gate in
            Task.detached(priority: .userInitiated) {
                gate.revoke()
                for receiver in receivers {
                    receiver.revokeActiveCommitSynchronously(matching: gate)
                }
            }
        }
        return DetachedFileWriteGrant(gate: detachedGate, revokeTask: revokeTask)
    }

    func finishRevokedFileTransfer(
        forSession sessionID: UUID?,
        failure: FileTransferFailure,
        notifyClient: Bool,
        revokedGrant: DetachedFileWriteGrant?
    ) async {
        guard let revokedGate = revokedGrant?.gate else {
            return
        }
        await revokedGrant?.revokeTask?.value
        for receiver in bulkReceivers {
            await receiver.revoke(
                sessionID: sessionID,
                failure: failure,
                notifyClient: notifyClient,
                expectedGate: revokedGate
            )
        }
    }

    func stopProductivity(
        forSession sessionID: UUID?,
        revokedGrant: DetachedFileWriteGrant? = nil,
        until deadline: ContinuousClock.Instant? = nil
    ) async {
        let targetGrant = revokedGrant ?? detachAndBeginRevokingFileWriteGrant(forSession: sessionID)
        stopHostClipboardSync(forSession: sessionID)
        stopFrontmostAppObservation(forSession: sessionID)
        endMicrophone(forSession: sessionID)
        let cleanupTask = Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            let audioTask = Task { @MainActor in
                await self.stopHostAudio(forSession: sessionID)
            }
            let fileTask = Task { @MainActor in
                await self.finishRevokedFileTransfer(
                    forSession: sessionID,
                    failure: .disconnected,
                    notifyClient: false,
                    revokedGrant: targetGrant
                )
            }
            await audioTask.value
            await fileTask.value
        }
        if let deadline {
            _ = await TeardownDeadline.wait(for: cleanupTask, until: deadline)
        } else {
            await cleanupTask.value
        }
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
            let access = await evaluateInteractiveAccess(forSession: item.sessionID, requireWelcomeSent: false)
            guard access != .sessionUnavailable else {
                continue
            }
            let candidateGate: CommitAuthorityGate? = if access == .allowed,
                                                         activeSessionWelcomeSent,
                                                         let current = productivity.fileWriteAuthorityGate,
                                                         current.sessionID == item.sessionID {
                current.gate
            } else {
                nil
            }
            let matchedGate: CommitAuthorityGate? = if let candidateGate, candidateGate.isCurrentlyAuthorized() {
                candidateGate
            } else {
                nil
            }
            if let candidateGate,
               candidateGate.wasDeniedByLiveAuthorization,
               isHosting,
               activeSessionID == item.sessionID,
               !isForcedViewOnly {
                await applyAccessibilityLoss(releaseHeldInputsOnLoss: true, notifyClient: true)
                guard isHosting, activeSessionID == item.sessionID else {
                    continue
                }
            }
            var authority = writeAuthority(isPermitted: matchedGate != nil, sessionID: item.sessionID)
            let (receiver, frame) = await receiver(for: item.frame, on: item.host)
            if case .interactive = authority, receiver === productivity.clipboardImages?.receiver,
               hostClipboardSyncPausedForMac {
                authority = .blocked
            }
            await receiver.receive(frame, sessionID: item.sessionID, authority: authority, commitGate: matchedGate)
            if let candidateGate,
               isHosting,
               activeSessionID == item.sessionID,
               !isForcedViewOnly,
               candidateGate.wasDeniedByLiveAuthorization || !accessibilityChecker.isAccessibilityTrusted() {
                await applyAccessibilityLoss(releaseHeldInputsOnLoss: true, notifyClient: true)
            }
        }
    }

    func writeAuthority(isPermitted: Bool, sessionID: UUID) -> FileWriteAuthority {
        guard isPermitted else {
            return .blocked
        }
        guard !power.powerControlPort.isScreenLockedForInput() else {
            return .screenLocked
        }
        return phoneHadPicture ? .interactive(sessionID: sessionID) : .blocked
    }

    func knowsLockedMac(sessionID: UUID, on host: HostSessionArbiter) async -> Bool {
        await host.negotiatedFeatures(for: sessionID)?.contains(.largeFiles) == true
    }

    func stopFilesOnLockedMac() async {
        guard let sessionID = activeSessionID else {
            return
        }
        let revokedGrant = detachAndBeginRevokingFileWriteGrant(forSession: sessionID, as: .screenLocked)
        refreshFileWriteAuthorityGate()
        await finishRevokedFileTransfer(
            forSession: sessionID,
            failure: .screenLocked,
            notifyClient: true,
            revokedGrant: revokedGrant
        )
    }

    private var bulkReceivers: [HostFileReceiver] {
        [productivity.fileReceiver, productivity.clipboardImages?.receiver].compactMap(\.self)
    }

    func ensureFileReceiver(on host: HostSessionArbiter) -> HostFileReceiver {
        if let existing = productivity.fileReceiver {
            return existing
        }
        let receiver = makeFileReceiver(staging: downloadsStaging, on: host)
        productivity.fileReceiver = receiver
        return receiver
    }

    func makeFileReceiver(staging: any DownloadsStaging, on host: HostSessionArbiter) -> HostFileReceiver {
        HostFileReceiver(staging: staging) { status, targetSessionID in
            var status = status
            if let older = status.statusForOlderPhones,
               await host.negotiatedFeatures(for: targetSessionID)?.contains(.largeFiles) != true {
                status = older
            }
            guard let payload = try? ControlMessage.fileTransfer(status).encode(),
                  let frame = try? WireFrame(channel: .control, payload: payload)
            else {
                return
            }
            try? await host.sendFrame(frame, forSession: targetSessionID)
        }
    }
}

private extension FileTransferStatus {
    var statusForOlderPhones: Self? {
        switch self {
        case let .needsSpace(id, _): .failed(id, .storage)
        case let .failed(id, .screenLocked): .failed(id, .viewOnly)
        case .credit, .saved, .failed: nil
        }
    }
}
