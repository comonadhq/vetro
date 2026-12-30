import CoreProtocol
import CryptoKit
import Foundation
import Synchronization

actor HostFileReceiver {
    typealias StatusSink = @Sendable (FileTransferStatus, UUID) async -> Void

    private let staging: any DownloadsStaging
    private let sendStatus: StatusSink
    private let commitGateSlot = Mutex<CommitAuthorityGate?>(nil)

    private var ledger = FileReceiveLedger()
    private var hasher = SHA256()
    private var stagedBytes: UInt64 = 0
    private var stagingURL: URL?
    private var activeSessionID: UUID?
    private var activeCommitGate: CommitAuthorityGate?
    private var activeAttemptToken: UUID?
    private var transferEpoch: UInt64 = 0

    init(staging: any DownloadsStaging, sendStatus: @escaping StatusSink) {
        self.staging = staging
        self.sendStatus = sendStatus
    }

    var isIdle: Bool {
        ledger.activeTransferID == nil
    }

    func receive(
        _ frame: BulkFrame,
        sessionID: UUID,
        authority: FileWriteAuthority,
        commitGate: CommitAuthorityGate? = nil
    ) async {
        let effectiveAuthority: FileWriteAuthority = if case .interactive = authority, let commitGate,
                                                        commitGate.isRevoked {
            commitGate.refusal == .screenLocked ? .screenLocked : .blocked
        } else {
            authority
        }
        let step = ledger.apply(frame, authority: effectiveAuthority)
        switch step {
        case let .openStaging(offer, grant):
            await handleOpenStaging(offer: offer, grant: grant, sessionID: sessionID, commitGate: commitGate)
        case let .append(chunk, grant):
            await handleAppend(chunk: chunk, grant: grant, sessionID: sessionID)
        case let .verifyAndCommit(offer):
            await handleVerifyAndCommit(offer: offer, sessionID: sessionID)
        case let .abort(transferID, failure):
            let replySession = activeSessionID ?? sessionID
            if ledger.activeTransferID == nil {
                await discardStagingAndReset()
            }
            await sendStatus(.failed(transferID, failure), replySession)
        case .ignore:
            break
        }
    }

    nonisolated func revokeActiveCommitSynchronously(matching expectedGate: CommitAuthorityGate? = nil) {
        commitGateSlot.withLock { gate in
            if let expectedGate, gate !== expectedGate {
                return
            }
            gate?.revoke()
            gate = nil
        }
    }

    func revoke(
        sessionID: UUID?,
        failure: FileTransferFailure,
        notifyClient: Bool,
        expectedGate: CommitAuthorityGate? = nil
    ) async {
        if let sessionID, let activeSession = activeSessionID, activeSession != sessionID {
            return
        }
        if let expectedGate, activeCommitGate !== expectedGate {
            return
        }
        let activeTransferID = ledger.activeTransferID
        let activeGate = activeCommitGate
        let attemptToken = activeAttemptToken
        revokeActiveCommitSynchronously(matching: expectedGate)
        let targetSession = activeSessionID ?? sessionID
        let committedName = attemptToken.flatMap { activeGate?.takeCommittedSavedName(for: $0) }
        let step = ledger.revoke(failure)
        await discardStagingAndReset()
        if notifyClient, let targetSession {
            if let activeTransferID, let committedName {
                await sendStatus(.saved(activeTransferID, savedName: committedName), targetSession)
            } else if case let .abort(transferID, reason) = step {
                await sendStatus(.failed(transferID, reason), targetSession)
            }
        }
    }

    func cancelTransfer(sessionID: UUID?, failure: FileTransferFailure, notifyClient: Bool) async {
        if let sessionID, let activeSession = activeSessionID, activeSession != sessionID {
            return
        }
        let targetSession = activeSessionID ?? sessionID
        let step = ledger.revoke(failure)
        await discardStagingAndReset()
        if notifyClient, let targetSession, case let .abort(transferID, reason) = step {
            await sendStatus(.failed(transferID, reason), targetSession)
        }
    }

    private func handleOpenStaging(
        offer: FileOffer,
        grant: FileTransferStatus,
        sessionID: UUID,
        commitGate: CommitAuthorityGate?
    ) async {
        let gate = commitGate ?? CommitAuthorityGate()
        guard !gate.isRevoked else {
            _ = ledger.revoke(gate.refusal)
            await discardStagingAndReset()
            await sendStatus(.failed(offer.transferID, gate.refusal), sessionID)
            return
        }
        transferEpoch &+= 1
        let epoch = transferEpoch
        hasher = SHA256()
        stagedBytes = 0
        activeSessionID = sessionID
        activeCommitGate = gate
        activeAttemptToken = UUID()
        commitGateSlot.withLock { $0 = gate }
        do {
            let url = try await staging.openStaging(for: offer, sessionID: sessionID)
            guard transferEpoch == epoch, ledger.activeTransferID == offer.transferID, !gate.isRevoked else {
                await staging.discard(staging: url)
                return
            }
            stagingURL = url
            await sendStatus(grant, sessionID)
        } catch {
            guard transferEpoch == epoch else {
                return
            }
            _ = ledger.revoke(.storage)
            await discardStagingAndReset()
            if case let .notEnoughSpace(missingBytes) = error {
                await sendStatus(.needsSpace(offer.transferID, missingBytes: missingBytes), sessionID)
            } else {
                await sendStatus(.failed(offer.transferID, .storage), sessionID)
            }
        }
    }

    private func handleAppend(chunk: FileChunk, grant: FileTransferStatus?, sessionID: UUID) async {
        guard let url = stagingURL else {
            _ = ledger.revoke(.storage)
            await discardStagingAndReset()
            await sendStatus(.failed(chunk.transferID, .storage), sessionID)
            return
        }
        let epoch = transferEpoch
        do {
            try await staging.append(chunk.bytes, to: url)
            guard transferEpoch == epoch, ledger.activeTransferID == chunk.transferID else {
                return
            }
            hasher.update(data: chunk.bytes)
            stagedBytes &+= UInt64(chunk.bytes.count)
            if let grant {
                await sendStatus(grant, sessionID)
            }
        } catch {
            guard transferEpoch == epoch else {
                return
            }
            _ = ledger.revoke(.storage)
            await discardStagingAndReset()
            await sendStatus(.failed(chunk.transferID, .storage), sessionID)
        }
    }

    private func handleVerifyAndCommit(offer: FileOffer, sessionID: UUID) async {
        guard let url = stagingURL else {
            ledger.finishCommit(offer.transferID)
            await discardStagingAndReset()
            await sendStatus(.failed(offer.transferID, .storage), sessionID)
            return
        }
        let digest = Data(hasher.finalize())
        guard stagedBytes == offer.size.value, digest == offer.digest.bytes else {
            ledger.finishCommit(offer.transferID)
            await discardStagingAndReset()
            await sendStatus(.failed(offer.transferID, .integrity), sessionID)
            return
        }
        guard let gate = activeCommitGate, let attemptToken = activeAttemptToken, !gate.isRevoked else {
            stagingURL = nil
            await staging.discard(staging: url)
            return
        }
        let epoch = transferEpoch
        stagingURL = nil
        let result = await staging.commitExclusive(
            attemptToken: attemptToken,
            staging: url,
            name: offer.name,
            authorityGate: gate
        )
        commitGateSlot.withLock { current in
            if current === gate {
                current = nil
            }
        }
        guard transferEpoch == epoch else {
            gate.clearCommittedResult(for: attemptToken)
            return
        }
        let finalStatus: FileTransferStatus
        switch result {
        case .revoked:
            return
        case let .committed(savedName):
            finalStatus = .saved(offer.transferID, savedName: savedName)
        case .nameSpaceExhausted, .storageFailed:
            finalStatus = .failed(offer.transferID, .storage)
        }
        gate.clearCommittedResult(for: attemptToken)
        ledger.finishCommit(offer.transferID)
        hasher = SHA256()
        stagedBytes = 0
        activeSessionID = nil
        activeCommitGate = nil
        activeAttemptToken = nil
        await sendStatus(finalStatus, sessionID)
    }

    private func discardStagingAndReset() async {
        commitGateSlot.withLock { $0 = nil }
        transferEpoch &+= 1
        let url = stagingURL
        stagingURL = nil
        activeSessionID = nil
        activeCommitGate = nil
        activeAttemptToken = nil
        stagedBytes = 0
        hasher = SHA256()
        if let url {
            await staging.discard(staging: url)
        }
    }
}
