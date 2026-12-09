import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func handleListCareApps(requestID: UUID, peer: CareSessionPeer) async {
        guard await verifyCareActionAllowed(
            action: .listApps,
            requestID: requestID,
            previewID: nil,
            peer: peer
        ) else {
            return
        }
        let uninstallWorker = care.uninstall
        let list = await Task.detached(priority: .userInitiated) {
            uninstallWorker.listInstalledApps(requestID: requestID)
        }.value

        if let refusalStatus = careAuthorityRefusalStatus(for: peer.sessionID) {
            await refuseAndAuditCareAction(
                action: .listApps,
                status: refusalStatus,
                requestID: requestID,
                previewID: nil,
                peer: peer
            )
            return
        }

        await recordCareAudit(
            CareAuditSummary(
                requestID: requestID,
                action: .listApps,
                paths: list.apps.map(\.bundlePath),
                result: .done
            ),
            peer: peer
        )
        if let refusalStatus = careAuthorityRefusalStatus(for: peer.sessionID) {
            await refuseAndAuditCareAction(
                action: .listApps,
                status: refusalStatus,
                requestID: requestID,
                previewID: nil,
                peer: peer
            )
            return
        }
        await sendCareMessage(.careAppList(list), peer: peer)
    }

    func handleRequestUninstallPreview(requestID: UUID, bundlePath: String, peer: CareSessionPeer) async {
        guard await verifyCareActionAllowed(
            action: .uninstallPreview,
            requestID: requestID,
            previewID: nil,
            peer: peer
        ) else {
            return
        }
        care.previewEpoch &+= 1
        let expectedEpoch = care.previewEpoch
        let uninstallWorker = care.uninstall
        let sessionID = peer.sessionID
        let outcome = await Task.detached(priority: .userInitiated) {
            uninstallWorker.buildPreview(requestID: requestID, sessionID: sessionID, bundlePath: bundlePath)
        }.value

        if let refusalStatus = careAuthorityRefusalStatus(for: peer.sessionID, expectedEpoch: expectedEpoch) {
            await refuseAndAuditCareAction(
                action: .uninstallPreview,
                status: refusalStatus,
                requestID: requestID,
                previewID: nil,
                peer: peer
            )
            return
        }

        await deliverUninstallPreviewOutcome(
            outcome,
            requestID: requestID,
            expectedEpoch: expectedEpoch,
            peer: peer
        )
    }

    func executeConfirmedUninstall(
        target: CareUninstallTargetItem,
        requestID: UUID,
        previewID: UUID,
        peer: CareSessionPeer,
        grant: CareConfirmGrant
    ) async {
        guard let reservation = await reserveCareAuditForConfirm(
            action: .uninstallConfirm,
            paths: [target.bundlePath],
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
                    action: .uninstallConfirm,
                    denials: [CareAuditDenial(path: nil, reason: CareAuditFormatter.statusLabel(.refusedViewOnly))],
                    result: .refusedViewOnly
                ),
                reservation: reservation,
                peer: peer
            )
            return
        }
        let uninstallWorker = care.uninstall
        let gate = care.authorityGate
        let outcome = await Task.detached(priority: .userInitiated) {
            uninstallWorker.confirm(
                target: target,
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
                action: .uninstallConfirm,
                paths: outcome.paths,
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

    private func deliverUninstallPreviewOutcome(
        _ outcome: Result<HostUninstallPreviewOutcome, HostUninstallRefusal>,
        requestID: UUID,
        expectedEpoch: UInt64,
        peer: CareSessionPeer
    ) async {
        switch outcome {
        case let .failure(refusal):
            let denial = CareAuditDenial(
                path: refusal.path,
                reason: CareAuditFormatter.denialReasonLabel(refusal.reason)
            )
            await recordCareAudit(
                CareAuditSummary(
                    requestID: requestID,
                    action: .uninstallPreview,
                    paths: [refusal.path],
                    denials: [denial],
                    result: refusal.status
                ),
                peer: peer
            )
            let skipped = (try? CareSkippedEntry(path: refusal.path, reason: refusal.reason)).map { [$0] } ?? []
            await sendCareResult(
                try? CareActionResult(
                    requestID: requestID,
                    previewID: nil,
                    action: .uninstallPreview,
                    status: refusal.status,
                    skippedEntries: skipped
                ),
                peer: peer
            )
        case let .success(previewOutcome):
            await recordCareAudit(
                CareAuditSummary(
                    requestID: requestID,
                    previewID: previewOutcome.payload.previewID,
                    action: .uninstallPreview,
                    paths: [previewOutcome.payload.bundlePath],
                    result: .done
                ),
                peer: peer
            )
            if let refusalStatus = careAuthorityRefusalStatus(for: peer.sessionID, expectedEpoch: expectedEpoch) {
                await refuseAndAuditCareAction(
                    action: .uninstallPreview,
                    status: refusalStatus,
                    requestID: requestID,
                    previewID: previewOutcome.payload.previewID,
                    peer: peer
                )
                return
            }
            care.previewLedger.record(previewOutcome.preview)
            await sendCareMessage(.carePreview(.uninstall(previewOutcome.payload)), peer: peer)
        }
    }
}
