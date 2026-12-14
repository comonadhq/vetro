import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization

extension HostSessionController {
    func handleRequestCleanupPreview(requestID: UUID, peer: CareSessionPeer) async {
        guard let grant = await authorizeCareReadRequest(
            action: .cleanupPreview,
            requestID: requestID,
            peer: peer
        ) else {
            return
        }
        let expectedEpoch = care.authorityGate.bumpPreviewEpoch()
        let cleanupWorker = care.cleanup
        let sessionID = peer.sessionID
        let outcome = await Task.detached(priority: .userInitiated) {
            cleanupWorker.buildPreview(requestID: requestID, sessionID: sessionID)
        }.value

        if let refusalStatus = await careAuthorityRefusalAfterLiveCheck(
            for: peer.sessionID,
            grant: grant,
            expectedEpoch: expectedEpoch
        ) {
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
        await commitAuditedCareReply(
            CareAuditSummary(
                requestID: requestID,
                previewID: outcome.payload.previewID,
                action: .cleanupPreview,
                paths: outcome.payload.entries.map(\.path),
                denials: denials,
                result: .done
            ),
            context: AuthorizedCareReplyContext(
                message: .carePreview(.cleanup(outcome.payload)),
                preview: outcome.preview,
                grant: grant,
                expectedEpoch: expectedEpoch
            ),
            peer: peer
        )
    }

    func authorizeCareReadRequest(
        action: CareActionKind,
        requestID: UUID,
        peer: CareSessionPeer
    ) async -> CareConfirmGrant? {
        guard await verifyCareActionAllowed(
            action: action,
            requestID: requestID,
            previewID: nil,
            peer: peer
        ) else {
            return nil
        }
        guard let grant = care.authorityGate.captureConfirmGrant(for: peer.sessionID) else {
            await refuseAndAuditCareAction(
                action: action,
                status: .refusedViewOnly,
                requestID: requestID,
                previewID: nil,
                peer: peer
            )
            return nil
        }
        return grant
    }

    struct AuthorizedCareReplyContext {
        let message: ControlMessage
        let preview: CarePreview?
        let grant: CareConfirmGrant
        let expectedEpoch: UInt64?

        init(
            message: ControlMessage,
            preview: CarePreview? = nil,
            grant: CareConfirmGrant,
            expectedEpoch: UInt64? = nil
        ) {
            self.message = message
            self.preview = preview
            self.grant = grant
            self.expectedEpoch = expectedEpoch
        }
    }

    func commitAuditedCareReply(
        _ summary: CareAuditSummary,
        context: AuthorizedCareReplyContext,
        peer: CareSessionPeer
    ) async {
        guard let reservation = await reserveCareAuditForOperation(summary, peer: peer) else {
            return
        }
        if let refusalStatus = await careAuthorityRefusalAfterLiveCheck(
            for: peer.sessionID,
            grant: context.grant,
            expectedEpoch: context.expectedEpoch
        ) {
            await refuseReservedConfirmAction(
                makeCareRefusalSummary(from: summary, status: refusalStatus),
                reservation: reservation,
                peer: peer
            )
            return
        }
        if let preview = context.preview {
            care.previewLedger.record(preview)
        }
        let capturedRevocation = Mutex<CareActionStatus?>(nil)
        let sendAuthorization = makeCareSendAuthorization(
            grant: context.grant,
            expectedEpoch: context.expectedEpoch,
            onRevoked: { status in
                capturedRevocation.withLock { current in
                    if current == nil {
                        current = status
                    }
                }
            }
        )
        let sendOutcome = await sendCareMessage(
            context.message,
            peer: peer,
            authorization: sendAuthorization
        )
        switch sendOutcome {
        case .sent:
            _ = await completeConfirmCareAudit(summary, reservation: reservation, peer: peer)
        case .revoked:
            clearRecordedPreviewIfMatching(context.preview, sessionID: peer.sessionID)
            let status = capturedRevocation.withLock { $0 }
                ?? careAuthorityRefusalStatus(
                    for: peer.sessionID,
                    grant: context.grant,
                    expectedEpoch: context.expectedEpoch
                )
                ?? .refusedViewOnly
            await refuseReservedConfirmAction(
                makeCareRefusalSummary(from: summary, status: status),
                reservation: reservation,
                peer: peer
            )
        case .transportFailed:
            clearRecordedPreviewIfMatching(context.preview, sessionID: peer.sessionID)
            _ = await completeConfirmCareAudit(
                makeCareRefusalSummary(from: summary, status: .failed),
                reservation: reservation,
                peer: peer
            )
        }
    }

    private func makeCareSendAuthorization(
        grant: CareConfirmGrant,
        expectedEpoch: UInt64?,
        onRevoked: @escaping @Sendable (CareActionStatus) -> Void
    ) -> ControlSendAuthorization {
        let gate = care.authorityGate
        return ControlSendAuthorization(
            isAuthorized: {
                if let status = gate.revocationStatus(for: grant, expectedEpoch: expectedEpoch) {
                    onRevoked(status)
                    return false
                }
                return true
            },
            performAuthorizedSubmit: { submit in
                if let status = gate.performAuthorizedSend(grant, expectedEpoch: expectedEpoch, submit) {
                    onRevoked(status)
                    return false
                }
                return true
            }
        )
    }

    private func clearRecordedPreviewIfMatching(_ preview: CarePreview?, sessionID: UUID) {
        if let preview, care.previewLedger.latestPreview?.previewID == preview.previewID {
            care.previewLedger.clear(forSession: sessionID)
        }
    }

    private func makeCareRefusalSummary(
        from summary: CareAuditSummary,
        status: CareActionStatus
    ) -> CareAuditSummary {
        CareAuditSummary(
            requestID: summary.requestID,
            previewID: summary.previewID,
            action: summary.action,
            denials: [CareAuditDenial(path: nil, reason: CareAuditFormatter.statusLabel(status))],
            result: status
        )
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
        _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        if let refusalStatus = care.authorityGate.revocationStatus(for: grant) {
            await refuseReservedConfirmAction(
                CareAuditSummary(
                    requestID: requestID,
                    previewID: previewID,
                    action: .cleanupConfirm,
                    denials: [CareAuditDenial(path: nil, reason: CareAuditFormatter.statusLabel(refusalStatus))],
                    result: refusalStatus
                ),
                reservation: reservation,
                peer: peer
            )
            return
        }
        let cleanupWorker = care.cleanup
        let gate = care.authorityGate
        let checker = accessibilityChecker
        let sessionID = peer.sessionID
        let outcome = await Task.detached(priority: .userInitiated) {
            cleanupWorker.confirm(
                targets: targets,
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

    func deliverConfirmAuditResult(
        _ result: CareActionResult,
        auditOK: Bool,
        peer: CareSessionPeer
    ) async {
        let deliveredResult: CareActionResult = if auditOK {
            result
        } else {
            (try? CareActionResult(
                requestID: result.requestID,
                previewID: result.previewID,
                action: result.action,
                status: .failed,
                removedCount: result.removedCount,
                freedBytes: result.freedBytes,
                skippedEntries: result.skippedEntries,
                omittedSkippedCount: result.omittedSkippedCount
            )) ?? result
        }
        await sendCareResult(deliveredResult, peer: peer)
    }

    func refuseReservedConfirmAction(
        _ summary: CareAuditSummary,
        reservation: CareAuditReservationToken,
        peer: CareSessionPeer
    ) async {
        let auditOK = await completeConfirmCareAudit(summary, reservation: reservation, peer: peer)
        let deliveredStatus: CareActionStatus = auditOK ? summary.result : .failed
        await sendCareResult(
            try? CareActionResult(
                requestID: summary.requestID,
                previewID: summary.previewID,
                action: summary.action,
                status: deliveredStatus
            ),
            peer: peer
        )
    }

    func recordPreNegotiationCareRefusal(_ rejection: PreNegotiationCareRejection) async {
        let summary: CareAuditSummary? = switch rejection.message {
        case let .listCareApps(requestID):
            CareAuditSummary(requestID: requestID, action: .listApps, result: .refusedNotReady)
        case let .requestCarePreview(requestID, .cleanup):
            CareAuditSummary(requestID: requestID, action: .cleanupPreview, result: .refusedNotReady)
        case let .requestCarePreview(requestID, .uninstall(bundlePath)):
            CareAuditSummary(
                requestID: requestID,
                action: .uninstallPreview,
                paths: [bundlePath],
                result: .refusedNotReady
            )
        case let .confirmCarePreview(requestID, previewID, kind):
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: kind.confirmAction,
                result: .refusedNotReady
            )
        case let .cancelCarePreview(requestID, previewID, kind):
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: kind.cancelAction,
                result: .refusedNotReady
            )
        default:
            nil
        }
        guard let summary else {
            return
        }
        let deviceName = pairedPeers
            .first(where: { $0.publicKeyHex == rejection.peerPublicKey.hexString })?.name ?? "Paired Client"
        let fingerprint = CareAuditFormatter.peerKeyFingerprint(for: rejection.peerPublicKey)
        let ok = await care.auditWriter.record(CareAuditAttempt(
            deviceName: deviceName,
            peerKeyFingerprint: fingerprint,
            sessionID: rejection.sessionID,
            requestID: summary.requestID,
            previewID: summary.previewID,
            action: summary.action,
            paths: summary.paths,
            denials: [CareAuditDenial(path: summary.paths.first, reason: "refused_not_ready")],
            result: .refusedNotReady
        ))
        if !ok {
            lastError = HostErrorNotice(area: .session, message: "Could not write the care audit log.")
        }
    }
}
