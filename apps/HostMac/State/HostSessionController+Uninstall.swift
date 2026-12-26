import CoreProtocol
import Foundation
import NetworkAdapters

enum UninstallRequest {
    case list(requestID: UUID)
    case preview(requestID: UUID, bundlePath: String)
    case confirm(requestID: UUID, previewID: UUID)

    init?(_ message: ControlMessage) {
        switch message {
        case let .listCareApps(requestID):
            self = .list(requestID: requestID)
        case let .requestCarePreview(requestID, .uninstall(bundlePath)):
            self = .preview(requestID: requestID, bundlePath: bundlePath)
        case let .confirmCarePreview(requestID, previewID):
            self = .confirm(requestID: requestID, previewID: previewID)
        default:
            return nil
        }
    }
}

extension HostSessionController {
    func handleUninstall(_ request: UninstallRequest, peer: CareSessionPeer) async {
        guard await !refusesOnLockedMac(request, peer: peer) else {
            return
        }
        switch request {
        case let .confirm(requestID, previewID):
            await handleConfirmUninstall(requestID: requestID, previewID: previewID, peer: peer)
        case let .list(requestID):
            readForRemoveApp(request, peer: peer) { await $0.handleListCareApps(requestID: requestID, peer: peer) }
        case let .preview(requestID, path):
            readForRemoveApp(request, peer: peer) { mac in
                await mac.handleRequestUninstallPreview(requestID: requestID, bundlePath: path, peer: peer)
            }
        }
    }

    private func readForRemoveApp(
        _ request: UninstallRequest,
        peer: CareSessionPeer,
        _ read: @escaping @MainActor (HostSessionController) async -> Void
    ) {
        care.uninstallReads.run { [weak self] in
            guard let self, await !self.refusesOnLockedMac(request, peer: peer) else {
                return
            }
            await read(self)
        }
    }

    private func refusesOnLockedMac(_ request: UninstallRequest, peer: CareSessionPeer) async -> Bool {
        guard power.powerControlPort.isScreenLockedForInput() else {
            return false
        }
        switch request {
        case let .list(requestID):
            await refuseOnLockedMac(.listApps, requestID: requestID, peer: peer)
        case let .preview(requestID, _):
            await refuseOnLockedMac(.uninstallPreview, requestID: requestID, peer: peer)
        case let .confirm(requestID, previewID):
            await refuseOnLockedMac(.uninstallConfirm, requestID: requestID, previewID: previewID, peer: peer)
        }
        return true
    }

    private func refuseOnLockedMac(
        _ action: CareActionKind,
        requestID: UUID,
        previewID: UUID? = nil,
        peer: CareSessionPeer
    ) async {
        await refuseAndAuditCareAction(
            action: action,
            status: .refusedNotReady,
            requestID: requestID,
            previewID: previewID,
            peer: peer
        )
    }

    private func handleListCareApps(requestID: UUID, peer: CareSessionPeer) async {
        guard let grant = await authorizeCareReadRequest(
            action: .listApps,
            requestID: requestID,
            peer: peer
        ) else {
            return
        }
        let uninstallWorker = care.uninstall
        let list = await Task.detached(priority: .userInitiated) {
            uninstallWorker.listInstalledApps(requestID: requestID)
        }.value

        if let refusalStatus = await careAuthorityRefusalAfterLiveCheck(for: peer.sessionID, grant: grant) {
            await refuseAndAuditCareAction(
                action: .listApps,
                status: refusalStatus,
                requestID: requestID,
                previewID: nil,
                peer: peer
            )
            return
        }

        await commitAuditedCareReply(
            CareAuditSummary(
                requestID: requestID,
                action: .listApps,
                paths: list.apps.map(\.bundlePath),
                result: .done
            ),
            context: AuthorizedCareReplyContext(message: .careAppList(list), grant: grant),
            peer: peer
        )
    }

    private func handleRequestUninstallPreview(requestID: UUID, bundlePath: String, peer: CareSessionPeer) async {
        guard let grant = await authorizeCareReadRequest(
            action: .uninstallPreview,
            requestID: requestID,
            peer: peer
        ) else {
            return
        }
        let expectedEpoch = care.authorityGate.bumpPreviewEpoch(of: .removeApp)
        let uninstallWorker = care.uninstall
        let sessionID = peer.sessionID
        let outcome = await Task.detached(priority: .userInitiated) {
            uninstallWorker.buildPreview(requestID: requestID, sessionID: sessionID, bundlePath: bundlePath)
        }.value

        if let refusalStatus = await careAuthorityRefusalAfterLiveCheck(
            for: peer.sessionID,
            grant: grant,
            expectedEpoch: expectedEpoch
        ) {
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
            grant: grant,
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
        _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        if let refusalStatus = care.authorityGate.revocationStatus(for: grant) {
            await refuseReservedConfirmAction(
                CareAuditSummary(
                    requestID: requestID,
                    previewID: previewID,
                    action: .uninstallConfirm,
                    denials: [CareAuditDenial(path: nil, reason: CareAuditFormatter.statusLabel(refusalStatus))],
                    result: refusalStatus
                ),
                reservation: reservation,
                peer: peer
            )
            return
        }
        let uninstallWorker = care.uninstall
        let gate = care.authorityGate
        let checker = accessibilityChecker
        let sessionID = peer.sessionID
        let outcome = await Task.detached(priority: .userInitiated) {
            uninstallWorker.confirm(
                target: target,
                requestID: requestID,
                previewID: previewID,
                authorizeMutation: { mutation in
                    guard checker.isAccessibilityTrusted() else {
                        gate.disarm(ifMatching: sessionID, reason: .refusedViewOnly)
                        return nil
                    }
                    return gate.performAuthorizedMutation(grant, mutation)
                }
            )
        }.value
        _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)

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
        grant: CareConfirmGrant,
        expectedEpoch: CarePreviewEpoch,
        peer: CareSessionPeer
    ) async {
        switch outcome {
        case let .failure(refusal):
            let denial = CareAuditDenial(
                path: refusal.path,
                reason: CareAuditFormatter.denialReasonLabel(refusal.reason)
            )
            let auditOK = await recordCareAudit(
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
            let deliveredStatus: CareActionStatus = auditOK ? refusal.status : .failed
            await sendCareResult(
                try? CareActionResult(
                    requestID: requestID,
                    previewID: nil,
                    action: .uninstallPreview,
                    status: deliveredStatus,
                    skippedEntries: skipped
                ),
                peer: peer
            )
        case let .success(previewOutcome):
            await commitAuditedCareReply(
                CareAuditSummary(
                    requestID: requestID,
                    previewID: previewOutcome.payload.previewID,
                    action: .uninstallPreview,
                    paths: [previewOutcome.payload.bundlePath],
                    result: .done
                ),
                context: AuthorizedCareReplyContext(
                    message: .carePreview(previewOutcome.payload),
                    preview: previewOutcome.preview,
                    grant: grant,
                    expectedEpoch: expectedEpoch
                ),
                peer: peer
            )
        }
    }
}
