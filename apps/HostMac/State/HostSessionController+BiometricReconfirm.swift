import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters

private func sleepBiometricReconfirmClock<C: Clock>(
    on clock: C,
    duration: Duration
) async throws where C.Duration == Duration {
    try await clock.sleep(for: duration)
}

extension HostSessionController {
    var isRemoteInputPausedForLocalConfirmation: Bool {
        biometricReconfirm.prompt != nil || preparingBiometricReconfirmRequestID != nil
    }

    func handleBiometricReconfirmControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        guard case let .biometricReconfirm(reconfirmMessage) = message else {
            return false
        }
        switch reconfirmMessage {
        case let .request(requestID):
            startBiometricReconfirmRequest(requestID: requestID, sessionID: sessionID, on: host)
            return true
        case let .cancel(requestID):
            await handleCancelBiometricReconfirm(requestID: requestID, sessionID: sessionID)
            return true
        case .result:
            return true
        }
    }

    func approveBiometricReconfirm(requestID: UUID, by hand: DesktopHand) -> Bool {
        guard hand.source != .program else {
            return false
        }
        Task { @MainActor [weak self] in
            await self?.resolveBiometricReconfirmApproval(requestID: requestID)
        }
        return true
    }

    func resolveBiometricReconfirmApproval(requestID: UUID) async {
        guard let shown = biometricReconfirm.approve(requestID: requestID) else {
            return
        }
        stopBiometricReconfirmExpiryWhenClosed()
        await restoreRemoteControlAfterBiometricConfirmationIfClosed()
        let peer = SessionPeer(
            sessionID: shown.sessionID,
            peerPublicKey: shown.peerPublicKey,
            deviceName: shown.clientName
        )
        let isUnlockedBefore = isMacUnlockedForBiometricReconfirm
        let isPaired = await (try? peerStore.containsPeer(publicKey: shown.peerPublicKey)) ?? false
        let isUnlocked = isUnlockedBefore && isMacUnlockedForBiometricReconfirm
        let status: BiometricReconfirmStatus = if !isPaired {
            .refusedNotPaired
        } else if !isUnlocked {
            .refusedScreenLocked
        } else {
            .approved
        }
        await recordBiometricReconfirmAudit(
            .status(status),
            requestID: shown.requestID,
            peer: peer
        )
        await sendBiometricReconfirmResult(
            requestID: shown.requestID,
            status: status,
            sessionID: shown.sessionID
        )
    }

    func denyBiometricReconfirm(requestID: UUID) {
        Task { @MainActor [weak self] in
            await self?.resolveBiometricReconfirmDenial(requestID: requestID)
        }
    }

    func resolveBiometricReconfirmDenial(requestID: UUID) async {
        guard let shown = biometricReconfirm.deny(requestID: requestID) else {
            return
        }
        stopBiometricReconfirmExpiryWhenClosed()
        await restoreRemoteControlAfterBiometricConfirmationIfClosed()
        let peer = SessionPeer(
            sessionID: shown.sessionID,
            peerPublicKey: shown.peerPublicKey,
            deviceName: shown.clientName
        )
        await recordBiometricReconfirmAudit(.status(.denied), requestID: shown.requestID, peer: peer)
        await sendBiometricReconfirmResult(
            requestID: shown.requestID,
            status: .denied,
            sessionID: shown.sessionID
        )
    }

    func handleScreenLockForBiometricReconfirm() async {
        guard let shown = biometricReconfirm.lockScreen() else {
            return
        }
        stopBiometricReconfirmExpiryWhenClosed()
        await restoreRemoteControlAfterBiometricConfirmationIfClosed()
        let peer = SessionPeer(
            sessionID: shown.sessionID,
            peerPublicKey: shown.peerPublicKey,
            deviceName: shown.clientName
        )
        await recordBiometricReconfirmAudit(.status(.refusedScreenLocked), requestID: shown.requestID, peer: peer)
        await sendBiometricReconfirmResult(
            requestID: shown.requestID,
            status: .refusedScreenLocked,
            sessionID: shown.sessionID
        )
    }

    func endBiometricReconfirm(of sessionID: UUID?) {
        guard let sessionID else {
            return
        }
        _ = biometricReconfirm.endSession(sessionID)
        biometricReconfirmPrepTask?.cancel()
        biometricReconfirmPrepTask = nil
        preparingBiometricReconfirmRequestID = nil
        cancelledBiometricReconfirmRequestIDs.removeAll()
        stopBiometricReconfirmExpiryWhenClosed()
        applyInteractivePolicy()
    }

    private var isMacUnlockedForBiometricReconfirm: Bool {
        !power.powerControlPort.isScreenLockedForInput()
            && power.powerControlPort.unlockSessionState().isUnlockedOnActiveConsole
    }

    private func startBiometricReconfirmRequest(
        requestID: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let peerPublicKey = activePeerPublicKey
        else {
            return
        }
        let peer = SessionPeer(
            sessionID: sessionID,
            peerPublicKey: peerPublicKey,
            deviceName: activePeerName ?? "Paired Device"
        )
        if preparingBiometricReconfirmRequestID != nil || biometricReconfirm.prompt != nil {
            Task { @MainActor [weak self] in
                await self?.refuseOverlappingBiometricReconfirm(
                    requestID: requestID,
                    sessionID: sessionID,
                    peer: peer,
                    on: host
                )
            }
            return
        }
        preparingBiometricReconfirmRequestID = requestID
        biometricReconfirmPrepTask = Task { @MainActor [weak self] in
            await self?.runPreparedBiometricReconfirm(
                requestID: requestID,
                sessionID: sessionID,
                peer: peer,
                on: host
            )
        }
    }

    private func refuseOverlappingBiometricReconfirm(
        requestID: UUID,
        sessionID: UUID,
        peer: SessionPeer,
        on host: HostSessionArbiter
    ) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.biometricReconfirm)
        else {
            return
        }
        await recordBiometricReconfirmAudit(.status(.refusedPending), requestID: requestID, peer: peer)
        await sendControl(
            .biometricReconfirm(.result(requestID: requestID, status: .refusedPending)),
            sessionID: sessionID,
            on: host
        )
    }

    private func isCurrentBiometricReconfirmPrep(requestID: UUID, sessionID: UUID) -> Bool {
        !Task.isCancelled
            && isHosting
            && activeSessionID == sessionID
            && activeSessionWelcomeSent
            && preparingBiometricReconfirmRequestID == requestID
    }

    private func clearBiometricReconfirmPrepIfCurrent(requestID: UUID, sessionID: UUID) {
        if activeSessionID == sessionID, preparingBiometricReconfirmRequestID == requestID {
            preparingBiometricReconfirmRequestID = nil
            biometricReconfirmPrepTask = nil
        }
    }

    private func runPreparedBiometricReconfirm(
        requestID: UUID,
        sessionID: UUID,
        peer: SessionPeer,
        on host: HostSessionArbiter
    ) async {
        defer {
            clearBiometricReconfirmPrepIfCurrent(requestID: requestID, sessionID: sessionID)
            if activeSessionID == sessionID {
                cancelledBiometricReconfirmRequestIDs.remove(requestID)
            }
        }
        guard isCurrentBiometricReconfirmPrep(requestID: requestID, sessionID: sessionID),
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.biometricReconfirm),
              isCurrentBiometricReconfirmPrep(requestID: requestID, sessionID: sessionID)
        else {
            return
        }
        let isPaired = await (try? peerStore.containsPeer(publicKey: peer.peerPublicKey)) ?? false
        guard isCurrentBiometricReconfirmPrep(requestID: requestID, sessionID: sessionID) else {
            return
        }
        if await abortPreparedReconfirmIfCancelled(requestID: requestID, sessionID: sessionID, peer: peer) {
            return
        }
        if isPaired, isMacUnlockedForBiometricReconfirm, biometricReconfirm.prompt == nil {
            await pauseRemoteControlForBiometricConfirmation(sessionID: sessionID, on: host)
        }
        guard isCurrentBiometricReconfirmPrep(requestID: requestID, sessionID: sessionID) else {
            return
        }
        if await abortPreparedReconfirmIfCancelled(requestID: requestID, sessionID: sessionID, peer: peer) {
            return
        }
        clearBiometricReconfirmPrepIfCurrent(requestID: requestID, sessionID: sessionID)
        await finishPreparedBiometricReconfirm(
            BiometricReconfirmPrompt(
                requestID: requestID,
                sessionID: sessionID,
                peerPublicKey: peer.peerPublicKey,
                clientName: peer.deviceName
            ),
            isPeerPaired: isPaired,
            peer: peer,
            on: host
        )
    }

    private func abortPreparedReconfirmIfCancelled(
        requestID: UUID,
        sessionID: UUID,
        peer: SessionPeer
    ) async -> Bool {
        guard activeSessionID == sessionID, cancelledBiometricReconfirmRequestIDs.contains(requestID) else {
            return false
        }
        clearBiometricReconfirmPrepIfCurrent(requestID: requestID, sessionID: sessionID)
        await restoreRemoteControlAfterBiometricConfirmationIfClosed()
        await recordBiometricReconfirmAudit(.cancelled, requestID: requestID, peer: peer)
        return true
    }

    private func finishPreparedBiometricReconfirm(
        _ incoming: BiometricReconfirmPrompt,
        isPeerPaired: Bool,
        peer: SessionPeer,
        on host: HostSessionArbiter
    ) async {
        let outcome = biometricReconfirm.receive(
            incoming,
            isScreenUnlocked: isMacUnlockedForBiometricReconfirm,
            isPeerPaired: isPeerPaired,
            at: unlockCoordinator.monotonicNow()
        )
        switch outcome {
        case let .shown(prompt):
            await recordBiometricReconfirmAudit(.requested, requestID: prompt.requestID, peer: peer)
            guard biometricReconfirm.prompt?.requestID == prompt.requestID else {
                return
            }
            scheduleBiometricReconfirmExpiry(for: prompt.requestID)
        case let .refused(status):
            clearBiometricReconfirmPrepIfCurrent(requestID: incoming.requestID, sessionID: incoming.sessionID)
            await restoreRemoteControlAfterBiometricConfirmationIfClosed()
            await recordBiometricReconfirmAudit(.status(status), requestID: incoming.requestID, peer: peer)
            await sendControl(
                .biometricReconfirm(.result(requestID: incoming.requestID, status: status)),
                sessionID: incoming.sessionID,
                on: host
            )
        }
    }

    private func handleCancelBiometricReconfirm(requestID: UUID, sessionID: UUID) async {
        if preparingBiometricReconfirmRequestID == requestID, activeSessionID == sessionID {
            cancelledBiometricReconfirmRequestIDs.insert(requestID)
            return
        }
        guard let cancelled = biometricReconfirm.cancel(requestID: requestID, sessionID: sessionID) else {
            return
        }
        stopBiometricReconfirmExpiryWhenClosed()
        await restoreRemoteControlAfterBiometricConfirmationIfClosed()
        let peer = SessionPeer(
            sessionID: cancelled.sessionID,
            peerPublicKey: cancelled.peerPublicKey,
            deviceName: cancelled.clientName
        )
        await recordBiometricReconfirmAudit(.cancelled, requestID: cancelled.requestID, peer: peer)
    }

    private func scheduleBiometricReconfirmExpiry(for requestID: UUID) {
        biometricReconfirmExpiry?.cancel()
        let clock = remoteSetupClock
        biometricReconfirmExpiry = Task { @MainActor [weak self] in
            guard await (try? sleepBiometricReconfirmClock(
                on: clock,
                duration: HostBiometricReconfirm.promptLifetime
            )) != nil else {
                return
            }
            await self?.expireBiometricReconfirm(requestID: requestID)
        }
    }

    private func expireBiometricReconfirm(requestID: UUID) async {
        guard let expired = biometricReconfirm.expire(requestID: requestID) else {
            return
        }
        stopBiometricReconfirmExpiryWhenClosed()
        await restoreRemoteControlAfterBiometricConfirmationIfClosed()
        let peer = SessionPeer(
            sessionID: expired.sessionID,
            peerPublicKey: expired.peerPublicKey,
            deviceName: expired.clientName
        )
        await recordBiometricReconfirmAudit(.status(.expired), requestID: expired.requestID, peer: peer)
        await sendBiometricReconfirmResult(
            requestID: expired.requestID,
            status: .expired,
            sessionID: expired.sessionID
        )
    }

    private func pauseRemoteControlForBiometricConfirmation(
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        applyInteractivePolicy()
        stopApprovedWork(forSession: sessionID)
        stopFollowing()
        cancelMenuSearch()
        disarmAndClearCareState(forSession: sessionID, reason: .refusedViewOnly)
        disarmAndCancelRemoteUpdate(forSession: sessionID, notifyReason: .viewOnlyDenied)
        stopHostClipboardImage(cancelIncoming: true)
        let revokedGrant = detachAndBeginRevokingFileWriteGrant(forSession: sessionID, as: .viewOnly)
        await inputEngine.setInputEnabled(false, forSession: sessionID, releaseReason: .viewOnlyEnabled)
        await finishRevokedFileTransfer(
            forSession: sessionID,
            failure: .viewOnly,
            notifyClient: true,
            revokedGrant: revokedGrant
        )
        await stopAsk(.fingerTookOver, sessionID: sessionID, on: host)
        await publishInputBlockIfChanged(sessionID: sessionID, on: host)
    }

    private func restoreRemoteControlAfterBiometricConfirmationIfClosed() async {
        guard !isRemoteInputPausedForLocalConfirmation else {
            return
        }
        applyInteractivePolicy()
        refreshCareAuthorityGate()
        refreshFileWriteAuthorityGate()
        refreshRemoteUpdateAuthorityGate()
        guard isHosting, let sessionID = activeSessionID, let host = sessionArbiter else {
            return
        }
        var syncResult = SessionInputSyncResult(inputEnabled: nil, revokedSessionID: nil, revokedGrant: nil)
        await enqueueInputPolicyUpdate(supersedesPrevious: false) { [weak self] _ in
            guard let self, self.activeSessionID == sessionID else {
                return
            }
            syncResult = await self.syncStableSessionInputState(for: sessionID, on: host)
        }
        await finishInlineRevokedTransfer(from: syncResult, notifyClient: true)
        await publishInputBlockIfChanged(sessionID: sessionID, on: host)
    }

    private func sendBiometricReconfirmResult(
        requestID: UUID,
        status: BiometricReconfirmStatus,
        sessionID: UUID
    ) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let arbiter = sessionArbiter
        else {
            return
        }
        await sendControl(
            .biometricReconfirm(.result(requestID: requestID, status: status)),
            sessionID: sessionID,
            on: arbiter
        )
    }

    private func stopBiometricReconfirmExpiryWhenClosed() {
        guard biometricReconfirm.prompt == nil else {
            return
        }
        biometricReconfirmExpiry?.cancel()
        biometricReconfirmExpiry = nil
    }

    private func recordBiometricReconfirmAudit(
        _ result: BiometricReconfirmAuditResult,
        requestID: UUID,
        peer: SessionPeer
    ) async {
        let refusal: String? = if case let .status(status) = result, status != .approved {
            status.label
        } else {
            nil
        }
        let attempt = CareAuditAttempt(
            deviceName: peer.deviceName,
            peerKeyFingerprint: CareAuditFormatter.peerKeyFingerprint(for: peer.peerPublicKey),
            sessionID: peer.sessionID,
            requestID: requestID,
            previewID: nil,
            auditAction: .biometricReconfirm,
            denials: refusal.map { [CareAuditDenial(path: nil, reason: $0)] } ?? [],
            outcome: .biometricReconfirm(result)
        )
        _ = await care.unlockAuditWriter.record(attempt)
    }
}
