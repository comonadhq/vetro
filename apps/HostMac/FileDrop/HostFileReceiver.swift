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
    private var transferEpoch: UInt64 = 0

    init(staging: any DownloadsStaging, sendStatus: @escaping StatusSink) {
        self.staging = staging
        self.sendStatus = sendStatus
    }

    func receive(_ frame: BulkFrame, sessionID: UUID, authority: FileWriteAuthority) async {
        let step = ledger.apply(frame, authority: authority)
        switch step {
        case let .openStaging(offer, grant):
            await handleOpenStaging(offer: offer, grant: grant, sessionID: sessionID)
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

    nonisolated func revokeActiveCommitSynchronously() {
        commitGateSlot.withLock { gate in
            gate?.revoke()
            gate = nil
        }
    }

    func revoke(sessionID: UUID?, failure: FileTransferFailure, notifyClient: Bool) async {
        if let sessionID, let activeSession = activeSessionID, activeSession != sessionID {
            return
        }
        revokeActiveCommitSynchronously()
        let targetSession = activeSessionID ?? sessionID
        let step = ledger.revoke(failure)
        await discardStagingAndReset()
        if notifyClient,
           case let .abort(transferID, reason) = step,
           let targetSession {
            await sendStatus(.failed(transferID, reason), targetSession)
        }
    }

    private func handleOpenStaging(offer: FileOffer, grant: FileTransferStatus, sessionID: UUID) async {
        transferEpoch &+= 1
        let epoch = transferEpoch
        hasher = SHA256()
        stagedBytes = 0
        activeSessionID = sessionID
        do {
            let url = try await staging.openStaging(for: offer, sessionID: sessionID)
            guard transferEpoch == epoch, ledger.activeTransferID == offer.transferID else {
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
            await sendStatus(.failed(offer.transferID, .storage), sessionID)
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
        let epoch = transferEpoch
        let gate = CommitAuthorityGate()
        commitGateSlot.withLock { $0 = gate }
        stagingURL = nil
        let result = await staging.commitExclusive(staging: url, name: offer.name, authorityGate: gate)
        commitGateSlot.withLock { current in
            if current === gate {
                current = nil
            }
        }
        guard transferEpoch == epoch else {
            return
        }
        ledger.finishCommit(offer.transferID)
        hasher = SHA256()
        stagedBytes = 0
        activeSessionID = nil
        switch result {
        case let .committed(savedName):
            await sendStatus(.saved(offer.transferID, savedName: savedName), sessionID)
        case .revoked:
            break
        case .nameSpaceExhausted, .storageFailed:
            await sendStatus(.failed(offer.transferID, .storage), sessionID)
        }
    }

    private func discardStagingAndReset() async {
        revokeActiveCommitSynchronously()
        transferEpoch &+= 1
        let url = stagingURL
        stagingURL = nil
        activeSessionID = nil
        stagedBytes = 0
        hasher = SHA256()
        if let url {
            await staging.discard(staging: url)
        }
    }
}
