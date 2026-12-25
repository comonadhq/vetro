import CoreProtocol
import Foundation
import NetworkAdapters

private struct CareStart {
    let action: CareActionKind
    let requestID: UUID
    var previewID: UUID?

    init?(_ message: ControlMessage) {
        switch message {
        case let .cleanup(.scan(requestID)):
            self.init(action: .cleanupPreview, requestID: requestID)
        case let .cleanup(.clean(requestID, previewID, _)):
            self.init(action: .cleanupConfirm, requestID: requestID, previewID: previewID)
        case let .listCareApps(requestID):
            self.init(action: .listApps, requestID: requestID)
        case let .requestCarePreview(requestID, .uninstall):
            self.init(action: .uninstallPreview, requestID: requestID)
        case let .confirmCarePreview(requestID, previewID):
            self.init(action: .uninstallConfirm, requestID: requestID, previewID: previewID)
        default:
            return nil
        }
    }

    private init(action: CareActionKind, requestID: UUID, previewID: UUID? = nil) {
        self.action = action
        self.requestID = requestID
        self.previewID = previewID
    }
}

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
        if sessionID == nil || care.cleanupRun?.sessionID == sessionID {
            care.cleanupRun?.stop.raise(.lostControl)
        }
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
        if let start = CareStart(message), power.powerControlPort.isScreenLockedForInput() {
            await refuseAndAuditCareAction(
                action: start.action,
                status: .refusedNotReady,
                requestID: start.requestID,
                previewID: start.previewID,
                peer: peer
            )
            return true
        }
        switch message {
        case let .listCareApps(requestID):
            await handleListCareApps(requestID: requestID, peer: peer)
            return true
        case let .requestCarePreview(requestID, target):
            switch target {
            case .cleanup:
                await refuseOldCleanupRequest(requestID: requestID, peer: peer)
            case let .uninstall(bundlePath):
                await handleRequestUninstallPreview(requestID: requestID, bundlePath: bundlePath, peer: peer)
            }
            return true
        case let .confirmCarePreview(requestID, previewID):
            await handleConfirmUninstall(requestID: requestID, previewID: previewID, peer: peer)
            return true
        case let .cancelCarePreview(requestID, previewID):
            await handleCancelUninstall(requestID: requestID, previewID: previewID, peer: peer)
            return true
        case let .cleanup(message):
            await handleCleanup(message, peer: peer)
            return true
        case let .openApps(message):
            handleOpenApps(message, peer: peer)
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

    private func refuseOldCleanupRequest(requestID: UUID, peer: CareSessionPeer) async {
        let summary = CareAuditSummary(
            requestID: requestID,
            action: .cleanupPreview,
            denials: [CareAuditDenial(path: nil, reason: CareAuditFormatter.statusLabel(.refusedPolicy))],
            result: .refusedPolicy
        )
        let auditOK = await recordCareAudit(summary, peer: peer)
        await sendCareResult(
            try? CareActionResult(
                requestID: requestID,
                previewID: nil,
                action: .cleanupPreview,
                status: auditOK ? .refusedPolicy : .failed
            ),
            peer: peer
        )
    }

    private func handleConfirmUninstall(requestID: UUID, previewID: UUID, peer: CareSessionPeer) async {
        guard await verifyCareActionAllowed(
            action: .uninstallConfirm,
            requestID: requestID,
            previewID: previewID,
            peer: peer
        ) else {
            return
        }
        guard let target = care.previewLedger.confirmUninstall(
            previewID: previewID,
            sessionID: peer.sessionID,
            at: care.now()
        ) else {
            await refuseAndAuditCareAction(
                action: .uninstallConfirm,
                status: .refusedStalePreview,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return
        }
        guard let grant = care.authorityGate.captureConfirmGrant(for: peer.sessionID) else {
            await refuseAndAuditCareAction(
                action: .uninstallConfirm,
                status: .refusedViewOnly,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return
        }
        await executeConfirmedUninstall(
            target: target,
            requestID: requestID,
            previewID: previewID,
            peer: peer,
            grant: grant
        )
    }

    private func handleCancelUninstall(requestID: UUID, previewID: UUID, peer: CareSessionPeer) async {
        guard await verifyCareActionAllowed(
            action: .uninstallCancel,
            requestID: requestID,
            previewID: previewID,
            peer: peer
        ) else {
            return
        }
        guard let target = care.previewLedger.cancelUninstall(previewID: previewID, sessionID: peer.sessionID) else {
            await refuseAndAuditCareAction(
                action: .uninstallCancel,
                status: .refusedStalePreview,
                requestID: requestID,
                previewID: previewID,
                peer: peer
            )
            return
        }
        let auditOK = await recordCareAudit(
            CareAuditSummary(
                requestID: requestID,
                previewID: previewID,
                action: .uninstallCancel,
                paths: [target.bundlePath],
                result: .cancelled
            ),
            peer: peer
        )
        await sendCareResult(
            try? CareActionResult(
                requestID: requestID,
                previewID: previewID,
                action: .uninstallCancel,
                status: auditOK ? .cancelled : .failed
            ),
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
            moves: summary.moves,
            result: summary.result,
            removedCount: summary.removedCount,
            freedBytes: summary.freedBytes
        )
        let ok = await care.auditWriter.record(attempt)
        if !ok {
            lastError = .careLogFailure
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
            moves: summary.moves,
            result: summary.result,
            removedCount: summary.removedCount,
            freedBytes: summary.freedBytes
        )
        let ok = await care.auditWriter.completeConfirm(attempt, reservation: reservation)
        if !ok {
            lastError = .careLogFailure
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
        guard let token = await reserveCareAudit(summary, peer: peer) else {
            await sendCareRefusal(summary, status: .failed, peer: peer)
            return nil
        }
        return token
    }

    func reserveCareAudit(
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
        if token == nil {
            lastError = .careLogFailure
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

    @discardableResult
    func sendCareMessage(
        _ message: ControlMessage,
        orElse refusal: ControlMessage,
        peer: CareSessionPeer,
        authorization: ControlSendAuthorization
    ) async -> CareSendOutcome {
        guard let payload = try? message.encode(),
              let primary = try? WireFrame(channel: .control, payload: payload),
              let refusalPayload = try? refusal.encode(),
              let fallback = try? WireFrame(channel: .control, payload: refusalPayload),
              let didSendMessage = try? await peer.host.sendSelectedFrame(
                  primary: primary,
                  fallback: fallback,
                  forSession: peer.sessionID,
                  authorization: authorization
              )
        else {
            return .transportFailed
        }
        return didSendMessage ? .sent : .revoked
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
        let summary = CareAuditSummary(
            requestID: requestID,
            previewID: previewID,
            action: action,
            denials: [CareAuditDenial(path: nil, reason: CareAuditFormatter.statusLabel(status))],
            result: status
        )
        let auditOK = await recordCareAudit(summary, peer: peer)
        await sendCareRefusal(summary, status: auditOK ? status : .failed, peer: peer)
    }
}
