import CoreProtocol
import Foundation
import InputEngine

@MainActor
final class HostPasswordPromptFillCoordinator {
    fileprivate enum PreconditionCheck {
        case allowed(BoundPasswordFillTarget)
        case refused(PasswordFillStatus)
    }

    fileprivate struct MintTarget {
        let requestID: UUID
        let boundTarget: BoundPasswordFillTarget
    }

    let unlockCoordinator: HostBiometricUnlockCoordinator
    let clock: @Sendable () -> Int64
    let monotonicNow: @Sendable () -> ContinuousClock.Instant
    let nonceGenerator: @Sendable () -> Data

    private(set) var activeChallenge: ActivePasswordFillChallenge?
    var attempts = SlidingWindow(limit: 3, length: .seconds(60))
    var refusalRecords = SlidingWindow(limit: 10, length: .seconds(60))
    var promptEpoch: UInt64 = 0
    var isEvaluationInFlight = false
    private(set) var hasLogFailure = false

    init(
        unlockCoordinator: HostBiometricUnlockCoordinator,
        services: HostUnlockServices,
        clock: @escaping @Sendable () -> Int64
    ) {
        self.unlockCoordinator = unlockCoordinator
        monotonicNow = services.monotonicNow
        self.clock = clock
        nonceGenerator = services.nonceGenerator ?? HostUnlockPasswordTyper.generateNonce
    }

    func currentState(gates: PasswordFillRuntimeGates, activeAlertID: UUID? = nil) -> PasswordFillStatePayload {
        currentState(isUnlockedSecureInputReady: gates.isUnlockedSecureInputReady, activeAlertID: activeAlertID)
    }

    func currentState(isUnlockedSecureInputReady: Bool, activeAlertID: UUID? = nil) -> PasswordFillStatePayload {
        unlockCoordinator.refreshConfiguredState()
        return PasswordFillStatePayload(
            isEnabled: unlockCoordinator.isPromptFillOptedIn && !unlockCoordinator.hasPendingErase,
            isConfigured: unlockCoordinator.isPromptFillReady,
            isSecureInputActive: isUnlockedSecureInputReady,
            activeAlertID: activeAlertID
        )
    }

    func clearChallenge(forSession sessionID: UUID? = nil) {
        promptEpoch &+= 1
        if let sessionID, activeChallenge?.challenge.holder.sessionID != sessionID { return }
        activeChallenge = nil
    }

    func issueChallenge(
        requestID: UUID,
        target: PasswordFillTarget,
        peer: SessionPeer,
        gates: PasswordFillRuntimeGates,
        auditWriter: CareAuditWriter
    ) async -> PasswordFillChallengeIssueOutcome {
        let boundTarget: BoundPasswordFillTarget
        switch checkChallengePreconditions(target: target, gates: gates) {
        case let .allowed(bound):
            boundTarget = bound
        case let .refused(refusal):
            await recordRefusal(refusal, requestID: requestID, peer: peer, auditWriter: auditWriter)
            return .refused(refusal)
        }
        let now = monotonicNow()
        guard attempts.placesLeft(at: now) > 0 else {
            await recordRefusal(.refusedRateLimited, requestID: requestID, peer: peer, auditWriter: auditWriter)
            return .refused(.refusedRateLimited)
        }
        if let keychainRefusal = mapKeychainPresenceRefusal() {
            await recordRefusal(keychainRefusal, requestID: requestID, peer: peer, auditWriter: auditWriter)
            return .refused(keychainRefusal)
        }
        return await mintChallenge(
            MintTarget(requestID: requestID, boundTarget: boundTarget),
            peer: peer,
            now: now,
            auditWriter: auditWriter
        )
    }

    func evaluateApproval(
        _ approval: PasswordFillApprovalPayload,
        peer: SessionPeer,
        hooks: PasswordFillExecutionHooks,
        auditWriter: CareAuditWriter
    ) async -> PasswordFillResultPayload {
        guard !isEvaluationInFlight else {
            return await refuse(
                .refusedExpiredOrReplay,
                requestID: approval.requestID,
                peer: peer,
                auditWriter: auditWriter
            )
        }
        isEvaluationInFlight = true
        hasLogFailure = false
        defer { isEvaluationInFlight = false }
        let now = monotonicNow()
        let taken = takeChallenge(matching: approval, from: peer, now: now)
        guard attempts.placesLeft(at: now) > 0 else {
            return await refuse(
                .refusedRateLimited,
                requestID: approval.requestID,
                peer: peer,
                auditWriter: auditWriter
            )
        }
        attempts.use(at: now)
        guard let taken else {
            return await finishAttempt(
                .refusedExpiredOrReplay,
                requestID: approval.requestID,
                peer: peer,
                auditWriter: auditWriter
            )
        }
        guard approval.biometricOutcome == .authenticated else {
            return await finishAttempt(
                .refusedBiometryFailed,
                requestID: approval.requestID,
                peer: peer,
                auditWriter: auditWriter
            )
        }
        return await runFill(taken, peer: peer, hooks: hooks, auditWriter: auditWriter)
    }

    private func storeActiveChallenge(_ challenge: ActivePasswordFillChallenge?) {
        activeChallenge = challenge
    }

    private func setLogFailure(_ failed: Bool) {
        hasLogFailure = failed
    }
}

private extension HostPasswordPromptFillCoordinator {
    func mintChallenge(
        _ mint: MintTarget,
        peer: SessionPeer,
        now: ContinuousClock.Instant,
        auditWriter: CareAuditWriter
    ) async -> PasswordFillChallengeIssueOutcome {
        let nonce = nonceGenerator()
        let expiresAt = UInt64(max(0, clock())) &+ PasswordFillChallengePayload.challengeTTLSeconds
        let challengeID = UUID()
        let resolvedTarget = mint.boundTarget.wireTarget
        guard let payload = try? PasswordFillChallengePayload(
            requestID: mint.requestID,
            challengeID: challengeID,
            nonce: nonce,
            expiresAtUnixSeconds: expiresAt,
            target: resolvedTarget
        ) else {
            await recordRefusal(.failedInjection, requestID: mint.requestID, peer: peer, auditWriter: auditWriter)
            return .refused(.failedInjection)
        }
        let isReplacingSameSession = activeChallenge.map {
            $0.challenge.holder == peer.holder && $0.challenge.isAlive(at: now)
        } ?? false
        storeActiveChallenge(ActivePasswordFillChallenge(
            requestID: mint.requestID,
            target: resolvedTarget,
            boundTarget: mint.boundTarget,
            challenge: SingleUseChallenge(
                id: challengeID,
                nonce: nonce,
                holder: peer.holder,
                issuedAt: now,
                lifetime: .seconds(PasswordFillChallengePayload.challengeTTLSeconds)
            )
        ))
        if !isReplacingSameSession {
            await recordWithinBudget(
                .challengeIssued,
                subject: UnlockAuditSubject(peer: peer, requestID: mint.requestID),
                auditWriter: auditWriter
            )
        }
        return .issued(payload)
    }

    func runFill(
        _ challenge: ActivePasswordFillChallenge,
        peer: SessionPeer,
        hooks: PasswordFillExecutionHooks,
        auditWriter: CareAuditWriter
    ) async -> PasswordFillResultPayload {
        let unlockEpoch = unlockCoordinator.policyEpoch
        let localEpoch = promptEpoch
        if let refusal = await checkPairedApprovalGates(
            boundTarget: challenge.boundTarget,
            hooks: hooks,
            unlockEpoch: unlockEpoch,
            localEpoch: localEpoch
        ) {
            return await finishAttempt(refusal, requestID: challenge.requestID, peer: peer, auditWriter: auditWriter)
        }
        let subject = UnlockAuditSubject(peer: peer, requestID: challenge.requestID)
        let reservation = await auditWriter.reserveForConfirm(
            auditAttempt(.passwordPromptFillAttempt, outcome: .started, subject: subject)
        )
        setLogFailure(reservation == nil)
        guard let reservation else {
            return PasswordFillResultPayload(requestID: challenge.requestID, status: .failedInjection)
        }
        let status = await executeType(challenge, unlockEpoch: unlockEpoch, localEpoch: localEpoch, hooks: hooks)
        _ = await auditWriter.completeConfirm(
            auditAttempt(.passwordPromptFillAttempt, outcome: .passwordFill(.status(status)), subject: subject),
            reservation: reservation
        )
        return PasswordFillResultPayload(requestID: challenge.requestID, status: status)
    }

    func executeType(
        _ challenge: ActivePasswordFillChallenge,
        unlockEpoch: UInt64,
        localEpoch: UInt64,
        hooks: PasswordFillExecutionHooks
    ) async -> PasswordFillStatus {
        await hooks.releaseAllInputs()
        if let preTypeRefusal = checkLiveApprovalGates(
            boundTarget: challenge.boundTarget,
            gates: hooks.liveGates(),
            unlockEpoch: unlockEpoch,
            localEpoch: localEpoch
        ) {
            return preTypeRefusal
        }
        let password: String
        switch unlockCoordinator.loadStoredPasswordForUnlock() {
        case let .loaded(loaded):
            password = loaded
        case let .failed(status):
            return status == .failedKeychainUnavailable ? .failedKeychainUnavailable : .refusedNotOptedIn
        }
        let typed = await hooks.typePassword(password, challenge.boundTarget.submitsReturn) { [weak self] in
            guard let self else { return false }
            return self.checkLiveApprovalGates(
                boundTarget: challenge.boundTarget,
                gates: hooks.liveGates(),
                unlockEpoch: unlockEpoch,
                localEpoch: localEpoch
            ) == nil
        }
        await hooks.releaseAllInputs()
        guard typed else {
            return checkLiveApprovalGates(
                boundTarget: challenge.boundTarget,
                gates: hooks.liveGates(),
                unlockEpoch: unlockEpoch,
                localEpoch: localEpoch
            ) ?? .failedInjection
        }
        return .filled
    }

    func checkChallengePreconditions(
        target: PasswordFillTarget,
        gates: PasswordFillRuntimeGates
    ) -> PreconditionCheck {
        guard unlockCoordinator.isOptedIn, unlockCoordinator.isPromptFillOptedIn,
              !unlockCoordinator.hasPendingErase, gates.isPeerPaired
        else { return .refused(.refusedNotOptedIn) }
        guard gates.isAccessibilityTrusted else { return .refused(.refusedAccessibilityDenied) }
        guard !gates.isViewOnly, !gates.isCaptureSuppressed else { return .refused(.refusedViewOnly) }
        guard gates.isUnlockedSecureInputReady,
              let recipient = gates.focusedRecipient,
              recipient.hasVerifiedIdentity,
              gates.sharedWindowOwnerPID == nil || recipient.processID == gates.sharedWindowOwnerPID
        else { return .refused(.refusedNotReady) }
        switch target {
        case .systemPrompt:
            guard let open = gates.openMacPrompt,
                  open.prompt.supportsBiometricPasswordFill,
                  open.ownerPID > 0,
                  recipient.processID == open.ownerPID
            else {
                return .refused(.refusedNotReady)
            }
            return .allowed(.systemPrompt(window: open.window, ownerPID: open.ownerPID, recipient: recipient))
        case .secureField:
            if let open = gates.openMacPrompt {
                guard open.prompt.supportsBiometricPasswordFill else { return .refused(.refusedNotReady) }
                if open.ownerPID > 0, recipient.processID == open.ownerPID {
                    return .allowed(.systemPrompt(window: open.window, ownerPID: open.ownerPID, recipient: recipient))
                }
            }
            return .allowed(.secureField(recipient: recipient))
        }
    }

    func checkPairedApprovalGates(
        boundTarget: BoundPasswordFillTarget,
        hooks: PasswordFillExecutionHooks,
        unlockEpoch: UInt64,
        localEpoch: UInt64
    ) async -> PasswordFillStatus? {
        if let refusal = checkLiveApprovalGates(
            boundTarget: boundTarget,
            gates: hooks.liveGates(),
            unlockEpoch: unlockEpoch,
            localEpoch: localEpoch
        ) {
            return refusal
        }
        guard await hooks.isPeerPaired() else { return .refusedNotOptedIn }
        return checkLiveApprovalGates(
            boundTarget: boundTarget,
            gates: hooks.liveGates(),
            unlockEpoch: unlockEpoch,
            localEpoch: localEpoch
        )
    }

    func checkLiveApprovalGates(
        boundTarget: BoundPasswordFillTarget,
        gates: PasswordFillRuntimeGates,
        unlockEpoch: UInt64,
        localEpoch: UInt64
    ) -> PasswordFillStatus? {
        guard unlockCoordinator.isOptedIn, unlockCoordinator.isPromptFillOptedIn,
              !unlockCoordinator.hasPendingErase else { return .refusedNotOptedIn }
        guard gates.isAccessibilityTrusted else { return .refusedAccessibilityDenied }
        guard !gates.isViewOnly, !gates.isCaptureSuppressed else { return .refusedViewOnly }
        guard unlockCoordinator.policyEpoch == unlockEpoch, promptEpoch == localEpoch else {
            return .refusedExpiredOrReplay
        }
        guard !gates.isScreenLockedForInput, gates.unlockSessionState.isUnlockedOnActiveConsole else {
            return .refusedNotReady
        }
        guard gates.isSecureEventInputEnabled, gates.openMacPrompt?.prompt.isPermissionPrompt != true else {
            return .refusedTargetChanged
        }
        return matchesBoundTarget(boundTarget, gates: gates) ? nil : .refusedTargetChanged
    }

    func matchesBoundTarget(_ boundTarget: BoundPasswordFillTarget, gates: PasswordFillRuntimeGates) -> Bool {
        guard let liveRecipient = gates.focusedRecipient,
              liveRecipient.hasVerifiedIdentity,
              gates.sharedWindowOwnerPID == nil || liveRecipient.processID == gates.sharedWindowOwnerPID
        else {
            return false
        }
        switch boundTarget {
        case let .systemPrompt(window, ownerPID, recipient):
            guard let open = gates.openMacPrompt,
                  open.prompt.supportsBiometricPasswordFill,
                  open.window == window,
                  open.ownerPID == ownerPID,
                  ownerPID > 0
            else {
                return false
            }
            return recipient.matches(liveRecipient)
        case let .secureField(recipient):
            guard gates.openMacPrompt?.ownerPID != recipient.processID else {
                return false
            }
            return recipient.matches(liveRecipient)
        }
    }

    func mapKeychainPresenceRefusal() -> PasswordFillStatus? {
        guard let refusal = unlockCoordinator.verifyStoredPasswordPresence() else { return nil }
        return refusal == .failedKeychainUnavailable ? .failedKeychainUnavailable : .refusedNotOptedIn
    }

    func takeChallenge(
        matching approval: PasswordFillApprovalPayload,
        from peer: SessionPeer,
        now: ContinuousClock.Instant
    ) -> ActivePasswordFillChallenge? {
        guard let current = activeChallenge else { return nil }
        storeActiveChallenge(nil)
        let isMatch = current.requestID == approval.requestID
            && current.challenge.isAlive(at: now)
            && current.challenge.matches(id: approval.challengeID, nonce: approval.nonce, from: peer.holder)
        return isMatch ? current : nil
    }

    func finishAttempt(
        _ status: PasswordFillStatus,
        requestID: UUID,
        peer: SessionPeer,
        auditWriter: CareAuditWriter
    ) async -> PasswordFillResultPayload {
        _ = await auditWriter.record(
            auditAttempt(
                .passwordPromptFillAttempt,
                outcome: .passwordFill(.status(status)),
                subject: UnlockAuditSubject(peer: peer, requestID: requestID)
            )
        )
        return PasswordFillResultPayload(requestID: requestID, status: status)
    }

    func refuse(
        _ status: PasswordFillStatus,
        requestID: UUID,
        peer: SessionPeer,
        auditWriter: CareAuditWriter
    ) async -> PasswordFillResultPayload {
        await recordRefusal(status, requestID: requestID, peer: peer, auditWriter: auditWriter)
        return PasswordFillResultPayload(requestID: requestID, status: status)
    }

    func recordRefusal(
        _ status: PasswordFillStatus,
        requestID: UUID,
        peer: SessionPeer,
        auditWriter: CareAuditWriter
    ) async {
        await recordWithinBudget(
            .status(status),
            subject: UnlockAuditSubject(peer: peer, requestID: requestID),
            auditWriter: auditWriter
        )
    }

    func recordWithinBudget(
        _ result: PasswordFillAuditResult,
        subject: UnlockAuditSubject,
        auditWriter: CareAuditWriter
    ) async {
        let now = monotonicNow()
        guard refusalRecords.placesLeft(at: now) > 0 else { return }
        refusalRecords.use(at: now)
        let isLast = refusalRecords.placesLeft(at: now) == 0
        _ = await auditWriter.record(
            auditAttempt(
                .passwordPromptFillAttempt,
                outcome: .passwordFill(result),
                subject: subject,
                note: isLast ? "next_refusals_not_recorded" : nil
            )
        )
    }

    func auditAttempt(
        _ action: HostAuditAction,
        outcome: CareAuditOutcome,
        subject: UnlockAuditSubject,
        note: String? = nil
    ) -> CareAuditAttempt {
        let refusal: String? = if case let .passwordFill(.status(status)) = outcome, status != .filled {
            status.label
        } else { nil }
        return CareAuditAttempt(
            deviceName: subject.deviceName,
            peerKeyFingerprint: subject.peerKeyFingerprint,
            sessionID: subject.sessionID,
            requestID: subject.requestID,
            previewID: nil,
            auditAction: action,
            denials: [refusal, note].compactMap(\.self).map { CareAuditDenial(path: nil, reason: $0) },
            outcome: outcome
        )
    }
}
