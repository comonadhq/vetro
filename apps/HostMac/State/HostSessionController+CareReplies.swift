import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization

extension HostSessionController {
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
            care.previewLedger.record(preview, at: care.now())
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

    func makeCareSendAuthorization(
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

    func clearRecordedPreviewIfMatching(_ preview: CarePreview?, sessionID: UUID) {
        if let preview, care.previewLedger.latestPreview?.previewID == preview.previewID {
            care.previewLedger.clear(forSession: sessionID)
        }
    }

    func makeCareRefusalSummary(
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
        await sendCareRefusal(summary, status: auditOK ? summary.result : .failed, peer: peer)
    }

    func sendCareRefusal(_ summary: CareAuditSummary, status: CareActionStatus, peer: CareSessionPeer) async {
        switch summary.action {
        case .cleanupPreview, .cleanupConfirm, .cleanupCancel:
            await sendCareMessage(.cleanup(.refused(requestID: summary.requestID, status)), peer: peer)
        case .listApps, .uninstallPreview, .uninstallConfirm, .uninstallCancel:
            await sendCareResult(
                try? CareActionResult(
                    requestID: summary.requestID,
                    previewID: summary.previewID,
                    action: summary.action,
                    status: status
                ),
                peer: peer
            )
        }
    }

    func recordPreNegotiationCareRefusal(_ rejection: PreNegotiationCareRejection) async {
        let deviceName = pairedPeers
            .first(where: { $0.publicKeyHex == rejection.peerPublicKey.hexString })?.name ?? "Paired Client"
        let refused = { (action: HostAuditAction, requestID: UUID, previewID: UUID?, path: String?) in
            CareAuditAttempt(
                deviceName: deviceName,
                peerKeyFingerprint: CareAuditFormatter.peerKeyFingerprint(for: rejection.peerPublicKey),
                sessionID: rejection.sessionID,
                requestID: requestID,
                previewID: previewID,
                auditAction: action,
                paths: [path].compactMap(\.self),
                denials: [CareAuditDenial(path: path, reason: "refused_not_ready")],
                outcome: .status(.refusedNotReady)
            )
        }
        let attempt: CareAuditAttempt? = switch rejection.message {
        case let .listCareApps(requestID):
            refused(.care(.listApps), requestID, nil, nil)
        case let .requestCarePreview(requestID, .cleanup), let .cleanup(.scan(requestID)):
            refused(.care(.cleanupPreview), requestID, nil, nil)
        case let .requestCarePreview(requestID, .uninstall(bundlePath)):
            refused(.care(.uninstallPreview), requestID, nil, bundlePath)
        case let .confirmCarePreview(requestID, previewID, _):
            refused(.care(.uninstallConfirm), requestID, previewID, nil)
        case let .cancelCarePreview(requestID, previewID, _):
            refused(.care(.uninstallCancel), requestID, previewID, nil)
        case let .cleanup(.clean(requestID, previewID, _)):
            refused(.care(.cleanupConfirm), requestID, previewID, nil)
        case let .openApps(.quit(requestID, _)):
            refused(.quitApp, requestID, nil, nil)
        default:
            nil
        }
        guard let attempt else {
            return
        }
        if await !care.auditWriter.record(attempt) {
            lastError = .careLogFailure
        }
    }
}
