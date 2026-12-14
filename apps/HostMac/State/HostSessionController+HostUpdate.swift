import CoreProtocol
import Foundation
import NetworkAdapters

extension HostSessionController {
    func installRemoteUpdateCallbacks() {
        remoteUpdate.driver.onRemoteEvent = { [weak self] event in
            self?.handleRemoteUpdateDriverEvent(event)
        }
        remoteUpdate.driver.onAuthorizeStaging = { [weak self] target in
            await self?.handleRemoteUpdateAuthorizeStaging(target) ?? false
        }
        remoteUpdate.driver.isStagingAuthorized = { [weak self] in
            self?.isRemoteUpdateStagingStillAuthorized() ?? false
        }
        remoteUpdate.driver.onBeforeRelaunch = { [weak self] target in
            await self?.handleRemoteUpdateBeforeRelaunch(target) ?? false
        }
        remoteUpdate.driver.onRelaunchHandoffFailed = { [weak self] reason in
            await self?.handleRemoteUpdateRelaunchHandoffFailed(reason)
        }
    }

    func refreshRemoteUpdateAuthorityGate() {
        guard isHosting, let sessionID = activeSessionID, activeSessionWelcomeSent else {
            disarmAndCancelRemoteUpdate(forSession: nil)
            return
        }
        guard !isViewOnly, !isForcedViewOnly else {
            disarmAndCancelRemoteUpdate(forSession: sessionID, notifyReason: .viewOnlyDenied)
            return
        }
        remoteUpdate.authorityGate.arm(sessionID: sessionID)
    }

    func disarmAndCancelRemoteUpdate(
        forSession sessionID: UUID? = nil,
        notifyReason: HostUpdateFailureReason? = nil
    ) {
        guard remoteUpdate.authorityGate.tryDisarm(ifMatching: sessionID),
              sessionID == nil || remoteUpdate.activePeer?.sessionID == sessionID else {
            return
        }
        let priorPeer = remoteUpdate.activePeer
        let priorCandidate = remoteUpdate.stagedCandidate
        let wasActive = remoteUpdate.isCheckingOrInstalling
        guard priorPeer != nil || wasActive else {
            return
        }
        let didCancelDriver = remoteUpdate.driver.cancelRemoteUpdate()
        remoteUpdate.resetFlowState()
        guard let priorPeer, wasActive || didCancelDriver else {
            return
        }
        let auditResult: HostUpdateAuditResult = notifyReason.map(HostUpdateAuditResult.failure) ?? .cancelled
        enqueueRemoteUpdateAuditAndSend { [weak self] in
            guard let self else { return }
            _ = await self.recordHostUpdateAudit(
                action: .hostUpdateCancel,
                result: auditResult,
                targetVersion: priorCandidate,
                peer: priorPeer
            )
            if let notifyReason {
                await self.sendHostUpdateStatus(.failed(notifyReason), peer: priorPeer)
            }
        }
    }

    func handleHostUpdateControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch message {
        case .checkHostUpdate:
            await handleCheckHostUpdate(sessionID: sessionID, on: host)
            return true
        case let .installHostUpdate(expectedVersion, expectedBuild):
            await handleInstallHostUpdate(
                expectedVersion: expectedVersion,
                expectedBuild: expectedBuild,
                sessionID: sessionID,
                on: host
            )
            return true
        case .cancelHostUpdate:
            await handleCancelHostUpdate(sessionID: sessionID, on: host)
            return true
        default:
            return false
        }
    }

    private func handleCheckHostUpdate(sessionID: UUID, on host: HostSessionArbiter) async {
        guard let peer = await verifyHostUpdateAccess(
            for: sessionID,
            on: host,
            auditAction: .hostUpdateCheck,
            targetVersion: nil
        ) else {
            return
        }
        if let unavailable = currentUpdateUnavailabilityReason() {
            await auditAndSendUpdateFailure(
                action: .hostUpdateCheck,
                reason: unavailable,
                targetVersion: nil,
                peer: peer,
                asUnavailable: true
            )
            return
        }
        if remoteUpdate.activePeer?.sessionID == peer.sessionID,
           !remoteUpdate.hasInstallRequest,
           !remoteUpdate.isRelaunchCommitted,
           let stagedAvailable = remoteUpdate.stagedAvailableInfo {
            _ = await recordHostUpdateAudit(
                action: .hostUpdateCheck,
                result: .available,
                targetVersion: stagedAvailable.available,
                peer: peer
            )
            await sendHostUpdateStatus(.available(stagedAvailable), peer: peer)
            return
        }
        if remoteUpdate.isRelaunchCommitted
            || remoteUpdate.isCheckingOrInstalling
            || remoteUpdate.driver.isBusyWithLocalUpdate {
            await auditAndSendUpdateFailure(action: .hostUpdateCheck, reason: .busy, targetVersion: nil, peer: peer)
            return
        }
        let newAttemptID = UUID()
        remoteUpdate.attemptID = newAttemptID
        remoteUpdate.authorityGate.armAttempt(newAttemptID, for: peer.sessionID)
        remoteUpdate.activePeer = peer
        remoteUpdate.stagedCandidate = nil
        remoteUpdate.stagedAvailableInfo = nil
        remoteUpdate.auditedAvailableCandidate = nil
        remoteUpdate.hasInstallRequest = false
        remoteUpdate.isCheckingOrInstalling = true
        if let rejection = remoteUpdate.driver.startRemoteCheck() {
            remoteUpdate.resetFlowState()
            await auditAndSendUpdateFailure(
                action: .hostUpdateCheck,
                reason: rejection,
                targetVersion: nil,
                peer: peer,
                asUnavailable: rejection == .selfBuilt || rejection == .unconfigured
            )
        }
    }

    private func handleInstallHostUpdate(
        expectedVersion: String,
        expectedBuild: String,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        let stagedVersion = remoteUpdate.stagedCandidate
        guard let expected = try? HostUpdateVersionInfo(version: expectedVersion, build: expectedBuild) else {
            let peer = makeRemoteUpdatePeer(sessionID: sessionID, on: host)
            await auditAndSendUpdateFailure(
                action: .hostUpdateInstall,
                reason: .versionMismatch,
                targetVersion: stagedVersion,
                peer: peer
            )
            return
        }
        guard let peer = await verifyHostUpdateAccess(
            for: sessionID,
            on: host,
            auditAction: .hostUpdateInstall,
            targetVersion: stagedVersion
        ), await validateInstallPreconditions(expected: expected, peer: peer) else {
            return
        }
        let outcome = await authorizeWithArbiter(for: peer)
        guard outcome == .accepted else {
            await handleArbiterDenial(
                outcome: outcome,
                action: .hostUpdateInstall,
                targetVersion: remoteUpdate.stagedCandidate,
                peer: peer
            )
            return
        }
        if let rejection = remoteUpdate.driver.startRemoteInstall(expected: expected) {
            let auditTarget = remoteUpdate.stagedCandidate
            if rejection != .versionMismatch, rejection != .busy {
                remoteUpdate.resetFlowState()
            }
            await auditAndSendUpdateFailure(
                action: .hostUpdateInstall,
                reason: rejection,
                targetVersion: auditTarget,
                peer: peer,
                asUnavailable: rejection == .selfBuilt || rejection == .unconfigured
            )
            return
        }
        remoteUpdate.hasInstallRequest = true
        _ = await recordHostUpdateAudit(
            action: .hostUpdateInstall,
            result: .installing,
            targetVersion: remoteUpdate.stagedCandidate,
            peer: peer
        )
    }

    private func validateInstallPreconditions(
        expected: HostUpdateVersionInfo,
        peer: RemoteUpdateSessionPeer
    ) async -> Bool {
        let stagedVersion = remoteUpdate.stagedCandidate
        if let unavailable = currentUpdateUnavailabilityReason() {
            await auditAndSendUpdateFailure(
                action: .hostUpdateInstall,
                reason: unavailable,
                targetVersion: stagedVersion,
                peer: peer,
                asUnavailable: true
            )
            return false
        }
        if remoteUpdate.hasInstallRequest || remoteUpdate.isRelaunchCommitted {
            await auditAndSendUpdateFailure(
                action: .hostUpdateInstall,
                reason: .busy,
                targetVersion: stagedVersion,
                peer: peer
            )
            return false
        }
        guard remoteUpdate.activePeer?.sessionID == peer.sessionID,
              let staged = stagedVersion,
              staged == expected
        else {
            await auditAndSendUpdateFailure(
                action: .hostUpdateInstall,
                reason: .versionMismatch,
                targetVersion: stagedVersion,
                peer: peer
            )
            return false
        }
        return true
    }

    private func handleCancelHostUpdate(sessionID: UUID, on host: HostSessionArbiter) async {
        let target = remoteUpdate.stagedCandidate
        guard let peer = await verifyHostUpdateAccess(
            for: sessionID,
            on: host,
            auditAction: .hostUpdateCancel,
            targetVersion: target
        ) else {
            return
        }
        guard remoteUpdate.authorityGate.tryCancelAttempt(forSession: peer.sessionID) else {
            await auditAndSendUpdateFailure(action: .hostUpdateCancel, reason: .busy, targetVersion: target, peer: peer)
            return
        }
        _ = remoteUpdate.driver.cancelRemoteUpdate()
        remoteUpdate.resetFlowState()
        _ = await recordHostUpdateAudit(
            action: .hostUpdateCancel,
            result: .cancelled,
            targetVersion: target,
            peer: peer
        )
        await sendHostUpdateStatus(.failed(.cancelled), peer: peer)
    }

    private func handleRemoteUpdateDriverEvent(_ event: HostRemoteUpdateEvent) {
        guard let peer = remoteUpdate.activePeer, isHosting, activeSessionID == peer.sessionID else {
            return
        }
        switch event {
        case .checking:
            enqueueRemoteUpdateSend(.checking, peer: peer)
        case let .downloading(percent):
            enqueueRemoteUpdateSend(.downloading(progressPercent: percent), peer: peer)
        case let .extracting(percent):
            enqueueRemoteUpdateSend(.extracting(progressPercent: percent), peer: peer)
        case let .readyToInstall(target):
            enqueueRemoteUpdateSend(.readyToInstall(target), peer: peer)
        case let .installing(target):
            enqueueRemoteUpdateSend(.installing(target), peer: peer)
        case .upToDate, .available, .unavailable, .failed:
            handleAuditedRemoteUpdateEvent(event, peer: peer)
        }
    }

    private func handleAuditedRemoteUpdateEvent(_ event: HostRemoteUpdateEvent, peer: RemoteUpdateSessionPeer) {
        let staged = remoteUpdate.stagedCandidate
        let action: HostAuditAction = remoteUpdate.hasInstallRequest ? .hostUpdateInstall : .hostUpdateCheck
        switch event {
        case .upToDate:
            remoteUpdate.resetFlowState()
            enqueueRemoteUpdateAuditAndSend { [weak self] in
                guard let self else { return }
                _ = await self.recordHostUpdateAudit(
                    action: .hostUpdateCheck,
                    result: .upToDate,
                    targetVersion: nil,
                    peer: peer
                )
                await self.sendHostUpdateStatus(.upToDate, peer: peer)
            }
        case let .available(info):
            let shouldAudit = remoteUpdate.auditedAvailableCandidate != info.available
            remoteUpdate.stagedCandidate = info.available
            remoteUpdate.stagedAvailableInfo = info
            remoteUpdate.auditedAvailableCandidate = info.available
            enqueueRemoteUpdateAuditAndSend { [weak self] in
                guard let self else { return }
                if shouldAudit {
                    _ = await self.recordHostUpdateAudit(
                        action: .hostUpdateCheck,
                        result: .available,
                        targetVersion: info.available,
                        peer: peer
                    )
                }
                await self.sendHostUpdateStatus(.available(info), peer: peer)
            }
        case let .unavailable(reason):
            remoteUpdate.resetFlowState()
            enqueueRemoteUpdateAuditAndSend { [weak self] in
                await self?.auditAndSendUpdateFailure(
                    action: action,
                    reason: reason,
                    targetVersion: staged,
                    peer: peer,
                    asUnavailable: true
                )
            }
        case let .failed(reason):
            remoteUpdate.resetFlowState()
            enqueueRemoteUpdateAuditAndSend { [weak self] in
                await self?.auditAndSendUpdateFailure(
                    action: action,
                    reason: reason,
                    targetVersion: staged,
                    peer: peer
                )
            }
        case .checking, .downloading, .extracting, .readyToInstall, .installing:
            break
        }
    }

    private func handleRemoteUpdateAuthorizeStaging(_ target: HostUpdateVersionInfo) async -> Bool {
        if let pendingTask = remoteUpdate.eventSendTask {
            await pendingTask.value
        }
        guard let attemptID = remoteUpdate.attemptID,
              let peer = remoteUpdate.activePeer,
              isSameLiveRelaunchAttempt(attemptID: attemptID, peer: peer, target: target)
        else {
            return false
        }
        let outcome = await authorizeAttemptWithArbiter(attemptID: attemptID, for: peer)
        guard outcome == .accepted,
              isSameLiveRelaunchAttempt(attemptID: attemptID, peer: peer, target: target)
        else {
            await handleArbiterDenial(
                outcome: outcome == .accepted ? .hostDisarmed : outcome,
                action: .hostUpdateInstall,
                targetVersion: target,
                peer: peer
            )
            return false
        }
        return true
    }

    private func isRemoteUpdateStagingStillAuthorized() -> Bool {
        guard let attemptID = remoteUpdate.attemptID,
              let peer = remoteUpdate.activePeer,
              let target = remoteUpdate.stagedCandidate,
              isSameLiveRelaunchAttempt(attemptID: attemptID, peer: peer, target: target)
        else {
            return false
        }
        let checker = accessibilityChecker
        return remoteUpdate.authorityGate.isAttemptAuthorized(
            sessionID: peer.sessionID,
            attemptID: attemptID,
            isAccessible: { checker.isAccessibilityTrusted() }
        ) == true
    }

    private func handleRemoteUpdateBeforeRelaunch(_ target: HostUpdateVersionInfo) async -> Bool {
        if let pendingTask = remoteUpdate.eventSendTask {
            await pendingTask.value
        }
        guard let attemptID = remoteUpdate.attemptID,
              let peer = remoteUpdate.activePeer,
              !remoteUpdate.isRelaunchCommitted,
              remoteUpdate.hasInstallRequest,
              remoteUpdate.stagedCandidate == target,
              await authorizeRelaunch(target: target, peer: peer),
              isSameLiveRelaunchAttempt(attemptID: attemptID, peer: peer, target: target) else {
            return false
        }
        guard await recordHostUpdateAudit(
            action: .hostUpdateRelaunch,
            result: .relaunching,
            targetVersion: target,
            peer: peer
        ) else {
            if remoteUpdate.attemptID == attemptID, !remoteUpdate.isRelaunchCommitted {
                await sendHostUpdateStatus(.failed(.installFailed), peer: peer)
                remoteUpdate.resetFlowState()
            }
            return false
        }
        guard isSameLiveRelaunchAttempt(attemptID: attemptID, peer: peer, target: target),
              await commitRelaunchWithArbiter(attemptID: attemptID, for: peer) == .accepted else {
            return false
        }
        remoteUpdate.committedRelaunchPeer = peer
        remoteUpdate.committedRelaunchTarget = target
        remoteUpdate.committedRelaunchResume = recordPendingUpdateRelaunchResume(target: target)
        await sendHostUpdateStatus(.relaunching(target), peer: peer)
        if activeSessionID == peer.sessionID {
            stopTunnelCongestionSampler()
        }
        await peer.host.endActiveSession(sessionID: peer.sessionID, reason: .hostUpdating)
        if activeSessionID == peer.sessionID {
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(peer.sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
        }
        await stopHosting()
        return true
    }

    private func isSameLiveRelaunchAttempt(
        attemptID: UUID,
        peer: RemoteUpdateSessionPeer,
        target: HostUpdateVersionInfo
    ) -> Bool {
        remoteUpdate.attemptID == attemptID
            && !remoteUpdate.isRelaunchCommitted
            && remoteUpdate.activePeer?.sessionID == peer.sessionID
            && remoteUpdate.hasInstallRequest
            && remoteUpdate.stagedCandidate == target
            && isHosting
            && activeSessionID == peer.sessionID
            && activeSessionWelcomeSent
            && !isViewOnly
            && !isForcedViewOnly
            && remoteUpdate.authorityGate.isArmed(for: peer.sessionID)
            && accessibilityChecker.isAccessibilityTrusted()
    }

    private func authorizeRelaunch(target: HostUpdateVersionInfo, peer: RemoteUpdateSessionPeer) async -> Bool {
        guard isHosting, activeSessionID == peer.sessionID, activeSessionWelcomeSent else {
            _ = await recordHostUpdateAudit(
                action: .hostUpdateRelaunch,
                result: .refusedNotReady,
                targetVersion: target,
                peer: peer
            )
            remoteUpdate.resetFlowState()
            return false
        }
        let outcome = await authorizeWithArbiter(for: peer)
        guard outcome == .accepted,
              isHosting,
              activeSessionID == peer.sessionID,
              !isViewOnly,
              !isForcedViewOnly,
              remoteUpdate.authorityGate.isArmed(for: peer.sessionID)
        else {
            await handleArbiterDenial(
                outcome: outcome == .accepted ? .hostDisarmed : outcome,
                action: .hostUpdateRelaunch,
                targetVersion: target,
                peer: peer
            )
            return false
        }
        return true
    }
}
