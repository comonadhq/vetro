import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func handleRequestCleanupPreview(requestID: UUID, peer: CareSessionPeer) async {
        guard await verifyCareActionAllowed(
            action: .cleanupPreview,
            requestID: requestID,
            previewID: nil,
            peer: peer
        ) else {
            return
        }
        care.previewEpoch &+= 1
        let expectedEpoch = care.previewEpoch
        let cleanupWorker = care.cleanup
        let sessionID = peer.sessionID
        let outcome = await Task.detached(priority: .userInitiated) {
            cleanupWorker.buildPreview(requestID: requestID, sessionID: sessionID)
        }.value

        if let refusalStatus = careAuthorityRefusalStatus(for: peer.sessionID, expectedEpoch: expectedEpoch) {
            await refuseAndAuditCareAction(
                action: .cleanupPreview,
                status: refusalStatus,
                requestID: requestID,
                previewID: nil,
                peer: peer
            )
            return
        }

        let denials = outcome.payload.skippedEntries.map {
            CareAuditDenial(path: $0.path, reason: CareAuditFormatter.denialReasonLabel($0.reason))
        }
        await recordCareAudit(
            CareAuditSummary(
                requestID: requestID,
                previewID: outcome.payload.previewID,
                action: .cleanupPreview,
                paths: outcome.payload.entries.map(\.path),
                denials: denials,
                result: .done
            ),
            peer: peer
        )
        if let refusalStatus = careAuthorityRefusalStatus(for: peer.sessionID, expectedEpoch: expectedEpoch) {
            await refuseAndAuditCareAction(
                action: .cleanupPreview,
                status: refusalStatus,
                requestID: requestID,
                previewID: outcome.payload.previewID,
                peer: peer
            )
            return
        }
        care.previewLedger.record(outcome.preview)
        await sendCareMessage(.carePreview(.cleanup(outcome.payload)), peer: peer)
    }

    func executeConfirmedCleanup(
        targets: [CareCleanupTargetItem],
        requestID: UUID,
        previewID: UUID,
        peer: CareSessionPeer,
        grant: CareConfirmGrant
    ) async {
        guard let reservation = await reserveCareAuditForConfirm(
            action: .cleanupConfirm,
            paths: targets.map(\.displayPath),
            requestID: requestID,
            previewID: previewID,
            peer: peer
        ) else {
            return
        }
        guard care.authorityGate.isValid(grant) else {
            await refuseReservedConfirmAction(
                CareAuditSummary(
                    requestID: requestID,
                    previewID: previewID,
                    action: .cleanupConfirm,
                    denials: [CareAuditDenial(path: nil, reason: CareAuditFormatter.statusLabel(.refusedViewOnly))],
                    result: .refusedViewOnly
                ),
                reservation: reservation,
                peer: peer
            )
            return
        }
        let cleanupWorker = care.cleanup
        let gate = care.authorityGate
        let outcome = await Task.detached(priority: .userInitiated) {
            cleanupWorker.confirm(
                targets: targets,
                requestID: requestID,
                previewID: previewID,
                authorizeMutation: { mutation in
                    gate.performAuthorizedMutation(grant, mutation)
                }
            )
        }.value

        let auditOK = await completeConfirmCareAudit(
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: .cleanupConfirm,
                paths: outcome.removedPaths,
                denials: outcome.denials,
                result: outcome.result.status,
                removedCount: outcome.result.removedCount,
                freedBytes: outcome.result.freedBytes
            ),
            reservation: reservation,
            peer: peer
        )
        await deliverConfirmAuditResult(outcome.result, auditOK: auditOK, peer: peer)
    }
}
