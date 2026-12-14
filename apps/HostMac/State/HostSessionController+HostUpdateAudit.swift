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

    func authorizeAttemptWithArbiter(
        attemptID: UUID,
        for peer: RemoteUpdateSessionPeer
    ) async -> ActiveSessionHostUpdateOutcome {
        let gate = remoteUpdate.authorityGate
        let checker = accessibilityChecker
        let sessionID = peer.sessionID
        let outcome = await peer.host.tryAuthorizeHostUpdateForActiveSession(
            sessionID: sessionID,
            performIfAuthorized: {
                gate.isAttemptAuthorized(
                    sessionID: sessionID,
                    attemptID: attemptID,
                    isAccessible: { checker.isAccessibilityTrusted() }
                )
            }
        )
        if outcome == .hostDisarmed || !accessibilityChecker.isAccessibilityTrusted() {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
        return outcome
    }

    func isSameInstallAttempt(
        attemptID: UUID,
        peer: RemoteUpdateSessionPeer,
        target: HostUpdateVersionInfo
    ) -> Bool {
        remoteUpdate.attemptID == attemptID
            && !remoteUpdate.isRelaunchCommitted
            && remoteUpdate.activePeer?.sessionID == peer.sessionID
            && remoteUpdate.hasInstallRequest
            && remoteUpdate.stagedCandidate == target
    }

    func isSameLiveRelaunchAttempt(
        attemptID: UUID,
        peer: RemoteUpdateSessionPeer,
        target: HostUpdateVersionInfo
    ) -> Bool {
        isSameInstallAttempt(attemptID: attemptID, peer: peer, target: target)
            && isHosting
            && activeSessionID == peer.sessionID
            && activeSessionWelcomeSent
            && !isViewOnly
            && !isForcedViewOnly
            && remoteUpdate.authorityGate.isArmed(for: peer.sessionID)
            && accessibilityChecker.isAccessibilityTrusted()
    }

    func authorizeLiveAttempt(
        attemptID: UUID,
        target: HostUpdateVersionInfo,
        peer: RemoteUpdateSessionPeer,
        action: HostAuditAction
    ) async -> Bool {
        guard remoteUpdate.attemptID == attemptID else {
            return false
        }
        guard isHosting, activeSessionID == peer.sessionID, activeSessionWelcomeSent else {
            _ = await recordHostUpdateAudit(
                action: action,
                result: .refusedNotReady,
                targetVersion: target,
                peer: peer
            )
            if remoteUpdate.attemptID == attemptID {
                remoteUpdate.resetFlowState()
            }
            return false
        }
        if !accessibilityChecker.isAccessibilityTrusted() {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
            if remoteUpdate.attemptID == attemptID {
                await handleArbiterDenial(outcome: .hostDisarmed, action: action, targetVersion: target, peer: peer)
            } else if remoteUpdate.attemptID == nil {
                await auditAndSendUpdateFailure(
                    action: action,
                    reason: .viewOnlyDenied,
                    targetVersion: target,
                    peer: peer
                )
            }
            return false
        }
        let outcome = await authorizeAttemptWithArbiter(attemptID: attemptID, for: peer)
        guard remoteUpdate.attemptID == attemptID else {
            return false
        }
        guard outcome == .accepted,
              isSameLiveRelaunchAttempt(attemptID: attemptID, peer: peer, target: target)
        else {
            await handleArbiterDenial(
                outcome: outcome == .accepted ? .hostDisarmed : outcome,
                action: action,
                targetVersion: target,
                peer: peer
            )
            return false
        }
        return true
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

    func handleRemoteUpdateCommittedPreparationFailed(_ reason: HostUpdateFailureReason) async {
        guard remoteUpdate.isRelaunchCommitted else {
            return
        }
        let committedPeer = remoteUpdate.committedRelaunchPeer
        let committedTarget = remoteUpdate.committedRelaunchTarget
        remoteUpdate.committedRelaunchPeer = nil
        remoteUpdate.committedRelaunchTarget = nil
        remoteUpdate.committedRelaunchResume = nil
        remoteUpdate.authorityGate.clearRelaunchCommitted()
        remoteUpdate.resetFlowState()
        await (committedPeer?.host ?? sessionArbiter)?.resumeAcceptingNewSessionsAfterFailedUpdate()
        refreshRemoteUpdateAuthorityGate()
        if let committedPeer {
            let failureTask = enqueueRemoteUpdateAuditAndSend { [weak self] in
                guard let self else { return }
                if self.isHosting, self.activeSessionID == committedPeer.sessionID {
                    await self.auditAndSendUpdateFailure(
                        action: .hostUpdateRelaunch,
                        reason: reason,
                        targetVersion: committedTarget,
                        peer: committedPeer
                    )
                } else {
                    _ = await self.recordHostUpdateAudit(
                        action: .hostUpdateRelaunch,
                        result: .failure(reason),
                        targetVersion: committedTarget,
                        peer: committedPeer
                    )
                }
            }
            await failureTask.value
        }
    }

    func handleRemoteUpdateRelaunchHandoffFailed(_ reason: HostUpdateFailureReason) async {
        guard remoteUpdate.isRelaunchCommitted else {
            return
        }
        let committedPeer = remoteUpdate.committedRelaunchPeer
        let committedTarget = remoteUpdate.committedRelaunchTarget
        let resume = remoteUpdate.relaunchResumeStore.consumeValid(nowUnixSeconds: clock())
            ?? remoteUpdate.committedRelaunchResume
        remoteUpdate.committedRelaunchPeer = nil
        remoteUpdate.committedRelaunchTarget = nil
        remoteUpdate.committedRelaunchResume = nil
        remoteUpdate.authorityGate.clearRelaunchCommitted()
        remoteUpdate.resetFlowState()
        await (committedPeer?.host ?? sessionArbiter)?.resumeAcceptingNewSessionsAfterFailedUpdate()
        if let committedPeer {
            _ = await recordHostUpdateAudit(
                action: .hostUpdateRelaunch,
                result: .failure(reason),
                targetVersion: committedTarget,
                peer: committedPeer
            )
        }
        if let resume {
            _ = await restoreHosting(using: resume)
        }
    }

    @discardableResult
    func resumeHostingAfterUpdateRelaunchIfNeeded() async -> Bool {
        guard !isHosting,
              let pending = remoteUpdate.relaunchResumeStore.consumeValid(nowUnixSeconds: clock())
        else {
            return false
        }
        return await restoreHosting(using: pending)
    }

    func restoreHosting(using pending: PendingHostUpdateRelaunchResume) async -> Bool {
        guard !isHosting else {
            return true
        }
        do {
            try await startHosting(port: pending.preferredPort)
        } catch {
            guard pending.preferredPort != 0 else {
                return false
            }
            do {
                try await startHosting(port: 0)
            } catch {
                return false
            }
        }
        guard isHosting else {
            return false
        }
        if pending.restoreTokenCloudflareNamedTunnel,
           cloudflareState.activeRoute == nil,
           !cloudflareState.namedHostname.isEmpty,
           !cloudflareState.tunnelTokenDraft.isEmpty {
            let loopbackPort = pending.cloudflareLoopbackPort ?? HostDualWebSocketServer.defaultLoopbackPort
            _ = try? await startCloudflareNamedTunnel(loopbackPort: loopbackPort)
        }
        return true
    }

    @discardableResult
    func recordPendingUpdateRelaunchResume(target: HostUpdateVersionInfo) -> PendingHostUpdateRelaunchResume {
        let restoreTokenTunnel = if case .cloudflareNamedTunnel = cloudflareState.activeRoute,
                                    cloudflareState.savedLocalTunnelSummary == nil {
            true
        } else {
            false
        }
        let pending = PendingHostUpdateRelaunchResume(
            recordedAtUnixSeconds: clock(),
            preferredPort: listeningPort ?? 0,
            restoreTokenCloudflareNamedTunnel: restoreTokenTunnel,
            cloudflareLoopbackPort: restoreTokenTunnel ? cloudflareState.loopbackPort : nil,
            targetVersion: target.version,
            targetBuild: target.build
        )
        remoteUpdate.relaunchResumeStore.record(pending)
        return pending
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
        let generation = remoteUpdate.sendGeneration
        enqueueRemoteUpdateAuditAndSend { [weak self] in
            guard let self, self.remoteUpdate.sendGeneration == generation else {
                return
            }
            await self.sendHostUpdateStatus(state, peer: peer)
        }
    }

    @discardableResult
    func enqueueRemoteUpdateAuditAndSend(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = remoteUpdate.eventSendTask
        let next = Task { @MainActor in
            await previous?.value
            await operation()
        }
        remoteUpdate.eventSendTask = next
        return next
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
