import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func verifyHostUpdateAccess(
        for sessionID: UUID,
        on host: HostSessionArbiter,
        auditAction: HostAuditAction,
        targetVersion: HostUpdateVersionInfo?
    ) async -> RemoteUpdateSessionPeer? {
        let peer = makeRemoteUpdatePeer(sessionID: sessionID, on: host)
        switch await evaluateInteractiveAccess(forSession: sessionID, requireWelcomeSent: true) {
        case .sessionUnavailable:
            return nil
        case .refusedViewOnly:
            await auditAndSendUpdateFailure(
                action: auditAction,
                reason: .viewOnlyDenied,
                targetVersion: targetVersion,
                peer: peer
            )
            return nil
        case .allowed:
            break
        }
        guard let features = await host.negotiatedFeatures(for: sessionID),
              features.contains(.hostRemoteUpdate),
              let phase = await host.resolvedSessionPhase(for: sessionID)
        else {
            return nil
        }
        switch await evaluateInteractiveAccess(forSession: sessionID, requireWelcomeSent: true) {
        case .sessionUnavailable:
            return nil
        case .refusedViewOnly:
            await auditAndSendUpdateFailure(
                action: auditAction,
                reason: .viewOnlyDenied,
                targetVersion: targetVersion,
                peer: peer
            )
            return nil
        case .allowed:
            guard case .active(_, inputEnabled: true, _) = phase else {
                await auditAndSendUpdateFailure(
                    action: auditAction,
                    reason: .viewOnlyDenied,
                    targetVersion: targetVersion,
                    peer: peer
                )
                return nil
            }
            remoteUpdate.authorityGate.arm(sessionID: sessionID)
            return peer
        }
    }

    func authorizeWithArbiter(for peer: RemoteUpdateSessionPeer) async -> ActiveSessionHostUpdateOutcome {
        let gate = remoteUpdate.authorityGate
        let checker = accessibilityChecker
        let sessionID = peer.sessionID
        let outcome = await peer.host.tryAuthorizeHostUpdateForActiveSession(
            sessionID: sessionID,
            performIfAuthorized: {
                guard checker.isAccessibilityTrusted() else {
                    gate.disarm(ifMatching: sessionID)
                    return nil
                }
                return gate.runIfArmed(for: sessionID) { true }
            }
        )
        if outcome == .hostDisarmed || !accessibilityChecker.isAccessibilityTrusted() {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
        return outcome
    }

    func commitRelaunchWithArbiter(
        attemptID: UUID,
        for peer: RemoteUpdateSessionPeer
    ) async -> ActiveSessionHostUpdateOutcome {
        let gate = remoteUpdate.authorityGate
        let checker = accessibilityChecker
        let sessionID = peer.sessionID
        let outcome = await peer.host.tryCommitHostUpdateRelaunchForActiveSession(
            sessionID: sessionID,
            performIfAuthorized: {
                gate.commitRelaunchIfArmed(
                    sessionID: sessionID,
                    attemptID: attemptID,
                    isAccessible: { checker.isAccessibilityTrusted() }
                )
            }
        )
        if outcome != .accepted, !accessibilityChecker.isAccessibilityTrusted() {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
        return outcome
    }

    func handleArbiterDenial(
        outcome: ActiveSessionHostUpdateOutcome,
        action: HostAuditAction,
        targetVersion: HostUpdateVersionInfo?,
        peer: RemoteUpdateSessionPeer
    ) async {
        remoteUpdate.resetFlowState()
        switch outcome {
        case .inputDisabled, .hostDisarmed:
            await auditAndSendUpdateFailure(
                action: action,
                reason: .viewOnlyDenied,
                targetVersion: targetVersion,
                peer: peer
            )
        case .sessionUnavailable, .featureNotNegotiated, .rejected, .accepted:
            _ = await recordHostUpdateAudit(
                action: action,
                result: .refusedNotReady,
                targetVersion: targetVersion,
                peer: peer
            )
        }
    }

    func currentUpdateUnavailabilityReason() -> HostUpdateFailureReason? {
        HostUpdatePolicy.unavailabilityReason(
            for: remoteUpdate.driver.availability,
            entitlementMode: remoteUpdate.driver.entitlementMode
        )
    }

    func makeRemoteUpdatePeer(sessionID: UUID, on host: HostSessionArbiter) -> RemoteUpdateSessionPeer {
        RemoteUpdateSessionPeer(
            sessionID: sessionID,
            host: host,
            deviceName: activePeerName ?? "Paired Client",
            peerKeyFingerprint: CareAuditFormatter.peerKeyFingerprint(for: activePeerPublicKey)
        )
    }

    func enqueueRemoteUpdateSend(_ state: HostUpdateState, peer: RemoteUpdateSessionPeer) {
        enqueueRemoteUpdateAuditAndSend { [weak self] in
            await self?.sendHostUpdateStatus(state, peer: peer)
        }
    }

    func enqueueRemoteUpdateAuditAndSend(_ operation: @escaping @MainActor () async -> Void) {
        let previous = remoteUpdate.eventSendTask
        remoteUpdate.eventSendTask = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }

    func auditAndSendUpdateFailure(
        action: HostAuditAction,
        reason: HostUpdateFailureReason,
        targetVersion: HostUpdateVersionInfo?,
        peer: RemoteUpdateSessionPeer,
        asUnavailable: Bool = false
    ) async {
        _ = await recordHostUpdateAudit(
            action: action,
            result: .failure(reason),
            targetVersion: targetVersion,
            peer: peer
        )
        let state: HostUpdateState = asUnavailable ? .unavailable(reason) : .failed(reason)
        await sendHostUpdateStatus(state, peer: peer)
    }

    func sendHostUpdateStatus(_ state: HostUpdateState, peer: RemoteUpdateSessionPeer) async {
        guard let payload = try? HostUpdateStatusPayload(
            current: remoteUpdate.driver.currentVersion.protocolVersionInfo,
            state: state
        ) else {
            return
        }
        await sendControl(.hostUpdateStatus(payload), sessionID: peer.sessionID, on: peer.host)
    }

    @discardableResult
    func recordHostUpdateAudit(
        action: HostAuditAction,
        result: HostUpdateAuditResult,
        targetVersion: HostUpdateVersionInfo?,
        peer: RemoteUpdateSessionPeer
    ) async -> Bool {
        let current = remoteUpdate.driver.currentVersion.protocolVersionInfo
        let currentLabel = "\(current.version) (\(current.build))"
        let targetLabel = targetVersion.map { "\($0.version) (\($0.build))" }
        let denials: [CareAuditDenial] = switch result {
        case let .failure(reason):
            [CareAuditDenial(path: nil, reason: reason.auditLabel)]
        case .refusedNotReady:
            [CareAuditDenial(path: nil, reason: result.label)]
        case .upToDate, .available, .installing, .relaunching, .cancelled:
            []
        }
        let attempt = CareAuditAttempt(
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            sessionID: peer.sessionID,
            requestID: UUID(),
            previewID: nil,
            auditAction: action,
            denials: denials,
            outcome: .hostUpdate(result),
            currentVersion: currentLabel,
            targetVersion: targetLabel
        )
        let ok = await care.auditWriter.record(attempt)
        if !ok {
            lastError = HostErrorNotice(area: .session, message: "Could not write the update audit log.")
        }
        return ok
    }
}
