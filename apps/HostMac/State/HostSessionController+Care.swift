import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func refreshCareAuthorityGate() {
        guard isHosting,
              let sessionID = activeSessionID,
              activeSessionWelcomeSent
        else {
            disarmAndClearCareState(reason: .refusedNotReady)
            return
        }
        guard !isViewOnly, !isForcedViewOnly else {
            disarmAndClearCareState(reason: .refusedViewOnly)
            return
        }
        care.authorityGate.arm(sessionID: sessionID)
    }

    func disarmAndClearCareState(forSession sessionID: UUID? = nil, reason: CareActionStatus = .refusedViewOnly) {
        care.authorityGate.disarm(ifMatching: sessionID, reason: reason)
        care.previewLedger.clear(forSession: sessionID)
    }

    func handleCareControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        let peer = CareSessionPeer(
            sessionID: sessionID,
            host: host,
            deviceName: activePeerName ?? "Paired Client",
            peerKeyFingerprint: CareAuditFormatter.peerKeyFingerprint(for: activePeerPublicKey)
        )
        switch message {
        case let .listCareApps(requestID):
            await handleListCareApps(requestID: requestID, peer: peer)
            return true
        case let .requestCarePreview(requestID, target):
            switch target {
            case .cleanup:
                await handleRequestCleanupPreview(requestID: requestID, peer: peer)
            case let .uninstall(bundlePath):
                await handleRequestUninstallPreview(requestID: requestID, bundlePath: bundlePath, peer: peer)
            }
            return true
        case let .confirmCarePreview(requestID, previewID, kind):
            await handleConfirmCarePreview(requestID: requestID, previewID: previewID, kind: kind, peer: peer)
            return true
        case let .cancelCarePreview(requestID, previewID, kind):
            await handleCancelCarePreview(requestID: requestID, previewID: previewID, kind: kind, peer: peer)
            return true
        default:
            return false
        }
    }

    func careAuthorityRefusalAfterLiveCheck(
        for sessionID: UUID,
        grant: CareConfirmGrant? = nil,
        expectedEpoch: UInt64? = nil
    ) async -> CareActionStatus? {
        _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        return careAuthorityRefusalStatus(for: sessionID, grant: grant, expectedEpoch: expectedEpoch)
    }

    func careAuthorityRefusalStatus(
        for sessionID: UUID,
        grant: CareConfirmGrant? = nil,
        expectedEpoch: UInt64? = nil
    ) -> CareActionStatus? {
        if let grant, let gateStatus = care.authorityGate.revocationStatus(for: grant, expectedEpoch: expectedEpoch) {
            return gateStatus
        }
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return .refusedNotReady
        }
        if isViewOnly || isForcedViewOnly {
            return .refusedViewOnly
        }
        if let expectedEpoch, care.authorityGate.currentPreviewEpoch() != expectedEpoch {
            return .refusedStalePreview
        }
        return nil
    }

    func verifyCareActionAllowed(
        action: CareActionKind,
        requestID: UUID,
        previewID: UUID?,
        peer: CareSessionPeer
    ) async -> Bool {
        if let status = careAuthorityRefusalStatus(for: peer.sessionID) {
            await refuseAndAuditCareAction(
                action: action,
                status: status,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return false
        }
        if let status = await careRefusalStatus(
            for: evaluateInteractiveAccess(forSession: peer.sessionID, requireWelcomeSent: true)
        ) {
            await refuseAndAuditCareAction(
                action: action,
                status: status,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return false
        }
        guard let phase = await peer.host.resolvedSessionPhase(for: peer.sessionID) else {
            await refuseAndAuditCareAction(
                action: action,
                status: .refusedNotReady,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return false
        }
        if let status = await careRefusalStatus(
            for: evaluateInteractiveAccess(forSession: peer.sessionID, requireWelcomeSent: true)
        ) {
            await refuseAndAuditCareAction(
                action: action,
                status: status,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return false
        }
        guard case .active(_, inputEnabled: true, _) = phase else {
            await refuseAndAuditCareAction(
                action: action,
                status: .refusedViewOnly,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return false
        }
        care.authorityGate.arm(sessionID: peer.sessionID)
        return true
    }

    private func careRefusalStatus(for decision: InteractiveAccessDecision) -> CareActionStatus? {
        switch decision {
        case .allowed:
            nil
        case .refusedViewOnly:
            .refusedViewOnly
        case .sessionUnavailable:
            .refusedNotReady
        }
    }

    func handleConfirmCarePreview(
        requestID: UUID,
        previewID: UUID,
        kind: CareOperationKind,
        peer: CareSessionPeer
    ) async {
        let pendingAction = kind.confirmAction
        guard await verifyCareActionAllowed(
            action: pendingAction,
            requestID: requestID,
            previewID: previewID,
            peer: peer
        ) else {
            return
        }
        guard let preview = care.previewLedger.consumeIfNewest(
            previewID: previewID,
            sessionID: peer.sessionID,
            expectedKind: kind
        ) else {
            await refuseAndAuditCareAction(
                action: pendingAction,
                status: .refusedStalePreview,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return
        }
        guard let grant = care.authorityGate.captureConfirmGrant(for: peer.sessionID) else {
            await refuseAndAuditCareAction(
                action: preview.actionForConfirm,
                status: .refusedViewOnly,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return
        }
        switch preview.kind {
        case let .cleanup(targets):
            await executeConfirmedCleanup(
                targets: targets,
                requestID: requestID,
                previewID: previewID,
                peer: peer,
                grant: grant
            )
        case let .uninstall(target):
            await executeConfirmedUninstall(
                target: target,
                requestID: requestID,
                previewID: previewID,
                peer: peer,
                grant: grant
            )
        }
    }

    func handleCancelCarePreview(
        requestID: UUID,
        previewID: UUID,
        kind: CareOperationKind,
        peer: CareSessionPeer
    ) async {
        let pendingAction = kind.cancelAction
        guard await verifyCareActionAllowed(
            action: pendingAction,
            requestID: requestID,
            previewID: previewID,
            peer: peer
        ) else {
            return
        }
        guard let cancelled = care.previewLedger.cancelIfNewest(
            previewID: previewID,
            sessionID: peer.sessionID,
            expectedKind: kind
        ) else {
            await refuseAndAuditCareAction(
                action: pendingAction,
                status: .refusedStalePreview,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return
        }
        let action = cancelled.actionForCancel
        let cancelledPaths: [String] = switch cancelled.kind {
        case let .cleanup(targets): targets.map(\.displayPath)
        case let .uninstall(target): [target.bundlePath]
        }
        let auditOK = await recordCareAudit(
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: action,
                paths: cancelledPaths,
                result: .cancelled
            ),
            peer: peer
        )
        let deliveredStatus: CareActionStatus = auditOK ? .cancelled : .failed
        await sendCareResult(
            try? CareActionResult(requestID: requestID, previewID: previewID, action: action, status: deliveredStatus),
            peer: peer
        )
    }

    @discardableResult
    func recordCareAudit(_ summary: CareAuditSummary, peer: CareSessionPeer) async -> Bool {
        let attempt = CareAuditAttempt(
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            sessionID: peer.sessionID,
            requestID: summary.requestID,
            previewID: summary.previewID,
            action: summary.action,
            paths: summary.paths,
            denials: summary.denials,
            result: summary.result,
            removedCount: summary.removedCount,
            freedBytes: summary.freedBytes
        )
        let ok = await care.auditWriter.record(attempt)
        if !ok {
            lastError = HostErrorNotice(area: .session, message: "Could not write the care audit log.")
        }
        return ok
    }

    @discardableResult
    func completeConfirmCareAudit(
        _ summary: CareAuditSummary,
        reservation: CareAuditReservationToken,
        peer: CareSessionPeer
    ) async -> Bool {
        let attempt = CareAuditAttempt(
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            sessionID: peer.sessionID,
            requestID: summary.requestID,
            previewID: summary.previewID,
            action: summary.action,
            paths: summary.paths,
            denials: summary.denials,
            result: summary.result,
            removedCount: summary.removedCount,
            freedBytes: summary.freedBytes
        )
        let ok = await care.auditWriter.completeConfirm(attempt, reservation: reservation)
        if !ok {
            lastError = HostErrorNotice(area: .session, message: "Could not write the care audit log.")
        }
        return ok
    }

    func reserveCareAuditForConfirm(
        action: CareActionKind,
        paths: [String],
        requestID: UUID,
        previewID: UUID?,
        peer: CareSessionPeer
    ) async -> CareAuditReservationToken? {
        await reserveCareAuditForOperation(
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: action,
                paths: paths,
                result: .done
            ),
            peer: peer
        )
    }

    func reserveCareAuditForOperation(
        _ summary: CareAuditSummary,
        peer: CareSessionPeer
    ) async -> CareAuditReservationToken? {
        let attempt = CareAuditAttempt(
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            sessionID: peer.sessionID,
            requestID: summary.requestID,
            previewID: summary.previewID,
            action: summary.action,
            paths: summary.paths,
            denials: summary.denials,
            outcome: .started
        )
        let token = await care.auditWriter.reserveForConfirm(attempt)
        guard let token else {
            lastError = HostErrorNotice(area: .session, message: "Could not write the care audit log.")
            await sendCareResult(
                try? CareActionResult(
                    requestID: summary.requestID,
                    previewID: summary.previewID,
                    action: summary.action,
                    status: .failed
                ),
                peer: peer
            )
            return nil
        }
        return token
    }

    @discardableResult
    func sendCareMessage(
        _ message: ControlMessage,
        peer: CareSessionPeer,
        authorization: ControlSendAuthorization? = nil
    ) async -> CareSendOutcome {
        guard let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return .transportFailed
        }
        do {
            let sent = try await peer.host.sendFrameIfAuthorized(
                frame,
                forSession: peer.sessionID,
                authorization: authorization
            )
            return sent ? .sent : .revoked
        } catch {
            return .transportFailed
        }
    }

    func sendCareResult(_ result: CareActionResult?, peer: CareSessionPeer) async {
        guard let result else {
            return
        }
        await sendCareMessage(.careActionResult(result), peer: peer)
    }

    func refuseAndAuditCareAction(
        action: CareActionKind,
        status: CareActionStatus,
        requestID: UUID,
        previewID: UUID?,
        peer: CareSessionPeer
    ) async {
        let reason = CareAuditFormatter.statusLabel(status)
        let auditOK = await recordCareAudit(
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: action,
                denials: [CareAuditDenial(path: nil, reason: reason)],
                result: status
            ),
            peer: peer
        )
        let deliveredStatus: CareActionStatus = auditOK ? status : .failed
        await sendCareResult(
            try? CareActionResult(
                requestID: requestID,
                previewID: previewID,
                action: action,
                status: deliveredStatus
            ),
            peer: peer
        )
    }
}
