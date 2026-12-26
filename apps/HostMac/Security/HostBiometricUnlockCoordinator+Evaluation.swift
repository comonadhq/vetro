import CoreProtocol
import Foundation

extension HostBiometricUnlockCoordinator {
    func mintChallenge(
        requestID: UUID,
        peer: UnlockPeerContext,
        now: ContinuousClock.Instant,
        auditWriter: CareAuditWriter
    ) async -> UnlockChallengeIssueOutcome {
        let nonce = nonceGenerator()
        let expiresAt = UInt64(max(0, clock())) &+ UnlockChallengePayload.challengeTTLSeconds
        let challengeID = UUID()
        guard let payload = try? UnlockChallengePayload(
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            expiresAtUnixSeconds: expiresAt
        ) else {
            await recordRefusal(
                .failedUnlockDidNotClear,
                requestID: requestID,
                peer: peer,
                auditWriter: auditWriter
            )
            return .refused(.failedUnlockDidNotClear)
        }
        let isReplacingSameSession: Bool = if let existing = activeChallenge {
            existing.sessionID == peer.sessionID
                && existing.peerPublicKeyHex == peer.peerPublicKey.hexString
                && existing.isAlive(at: now)
        } else {
            false
        }
        activeChallenge = ActiveUnlockChallenge(
            sessionID: peer.sessionID,
            peerPublicKeyHex: peer.peerPublicKey.hexString,
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            issuedAt: now
        )
        if !isReplacingSameSession {
            await recordWithinBudget(
                .challengeIssued,
                subject: UnlockAuditSubject(peer: peer, requestID: requestID),
                auditWriter: auditWriter
            )
        }
        return .issued(payload)
    }

    func runUnlock(
        requestID: UUID,
        peer: UnlockPeerContext,
        hooks: UnlockExecutionHooks,
        auditWriter: CareAuditWriter
    ) async -> UnlockResultPayload {
        let startEpoch = policyEpoch
        if let refusal = await checkPairedApprovalGates(hooks: hooks, expectedEpoch: startEpoch) {
            return await finishAttempt(refusal, requestID: requestID, peer: peer, auditWriter: auditWriter)
        }
        let subject = UnlockAuditSubject(peer: peer, requestID: requestID)
        let reservation = await auditWriter.reserveForConfirm(
            auditAttempt(.biometricUnlockAttempt, outcome: .started, subject: subject)
        )
        hasLogFailure = reservation == nil
        guard let reservation else {
            return UnlockResultPayload(requestID: requestID, status: .failedUnlockDidNotClear)
        }
        let status = await executeWakeTypeAndVerify(expectedEpoch: startEpoch, hooks: hooks)
        _ = await auditWriter.completeConfirm(
            auditAttempt(.biometricUnlockAttempt, outcome: .biometricUnlock(.status(status)), subject: subject),
            reservation: reservation
        )
        return UnlockResultPayload(requestID: requestID, status: status)
    }

    func checkPairedApprovalGates(
        hooks: UnlockExecutionHooks,
        expectedEpoch: UInt64
    ) async -> UnlockActionStatus? {
        if let refusal = checkLiveApprovalGates(hooks: hooks, expectedEpoch: expectedEpoch) {
            return refusal
        }
        guard await hooks.isPeerPaired() else {
            return .refusedNotOptedIn
        }
        return checkLiveApprovalGates(hooks: hooks, expectedEpoch: expectedEpoch)
    }

    func executeWakeTypeAndVerify(
        expectedEpoch: UInt64,
        hooks: UnlockExecutionHooks
    ) async -> UnlockActionStatus {
        _ = hooks.wakeDisplay()
        if wakeSettleDelay > .zero {
            try? await sleepPowerClock(on: unlockClock, duration: wakeSettleDelay)
        }
        await hooks.releaseAllInputs()
        if let preTypeRefusal = checkLiveApprovalGates(hooks: hooks, expectedEpoch: expectedEpoch) {
            return preTypeRefusal
        }
        let password: String
        switch loadStoredPasswordForUnlock() {
        case let .loaded(loaded):
            password = loaded
        case let .failed(status):
            return status
        }
        isOpenedByPhone = true
        let typed = await hooks.typePassword(password) { [weak self] in
            guard let self else { return false }
            return self.checkLiveApprovalGates(hooks: hooks, expectedEpoch: expectedEpoch) == nil
        }
        await hooks.releaseAllInputs()
        guard typed else {
            return checkLiveApprovalGates(hooks: hooks, expectedEpoch: expectedEpoch) ?? .failedUnlockDidNotClear
        }
        let unlocked = await pollUntilScreenUnlocked(
            expectedEpoch: expectedEpoch,
            unlockSessionState: hooks.unlockSessionState
        )
        guard unlocked else {
            return .failedUnlockDidNotClear
        }
        return .unlocked
    }

    func pollUntilScreenUnlocked(
        expectedEpoch: UInt64,
        unlockSessionState: () -> HostUnlockSessionState
    ) async -> Bool {
        if unlockSessionState().isUnlockedOnActiveConsole {
            return true
        }
        for _ in 0 ..< unlockPollAttempts {
            guard policyEpoch == expectedEpoch else {
                return false
            }
            if unlockPollInterval > .zero {
                try? await sleepPowerClock(on: unlockClock, duration: unlockPollInterval)
            }
            if unlockSessionState().isUnlockedOnActiveConsole {
                return true
            }
        }
        return false
    }

    func checkChallengePreconditions(gates: UnlockRuntimeGates) -> UnlockActionStatus? {
        guard isOptedIn, !hasPendingErase, gates.isPeerPaired else { return .refusedNotOptedIn }
        guard gates.isAccessibilityTrusted else { return .refusedAccessibilityDenied }
        guard !gates.isViewOnly else { return .refusedViewOnly }
        guard gates.unlockSessionState.isEligibleForRemoteUnlock else { return .refusedNotLocked }
        return nil
    }

    func checkLiveApprovalGates(hooks: UnlockExecutionHooks, expectedEpoch: UInt64) -> UnlockActionStatus? {
        guard isOptedIn, !hasPendingErase else { return .refusedNotOptedIn }
        guard hooks.isAccessibilityTrusted() else { return .refusedAccessibilityDenied }
        guard !hooks.isViewOnly() else { return .refusedViewOnly }
        guard hooks.unlockSessionState().isEligibleForRemoteUnlock else { return .refusedNotLocked }
        guard policyEpoch == expectedEpoch else { return .refusedExpiredOrReplay }
        return nil
    }

    func verifyStoredPasswordPresence() -> UnlockActionStatus? {
        do {
            let exists = try passwordStore.hasStoredPassword()
            hasStoredPassword = exists
            return exists ? nil : .refusedNotOptedIn
        } catch {
            return .failedKeychainUnavailable
        }
    }

    func loadStoredPasswordForUnlock() -> LoadedUnlockPassword {
        do {
            guard let loaded = try passwordStore.loadPassword(), !loaded.isEmpty else {
                hasStoredPassword = false
                return .failed(.refusedNotOptedIn)
            }
            hasStoredPassword = true
            return .loaded(loaded)
        } catch {
            return .failed(.failedKeychainUnavailable)
        }
    }

    func takeChallenge(
        matching approval: UnlockApprovalPayload,
        from peer: UnlockPeerContext,
        now: ContinuousClock.Instant
    ) -> Bool {
        guard let current = activeChallenge else {
            return false
        }
        activeChallenge = nil
        return current.isAlive(at: now)
            && current.sessionID == peer.sessionID
            && current.peerPublicKeyHex == peer.peerPublicKey.hexString
            && current.requestID == approval.requestID
            && current.challengeID == approval.challengeID
            && Self.constantTimeEqual(current.nonce, approval.nonce)
    }

    func hasAttemptLeft(at now: ContinuousClock.Instant) -> Bool {
        attemptTimes.removeAll { now - $0 >= Self.rateLimitWindow }
        return attemptTimes.count < Self.maxAttemptsPerWindow
    }

    func finishAttempt(
        _ status: UnlockActionStatus,
        requestID: UUID,
        peer: UnlockPeerContext,
        auditWriter: CareAuditWriter
    ) async -> UnlockResultPayload {
        _ = await recordAudit(
            action: .biometricUnlockAttempt,
            result: .status(status),
            subject: UnlockAuditSubject(peer: peer, requestID: requestID),
            auditWriter: auditWriter
        )
        return UnlockResultPayload(requestID: requestID, status: status)
    }

    func refuse(
        _ status: UnlockActionStatus,
        requestID: UUID,
        peer: UnlockPeerContext,
        auditWriter: CareAuditWriter
    ) async -> UnlockResultPayload {
        await recordRefusal(status, requestID: requestID, peer: peer, auditWriter: auditWriter)
        return UnlockResultPayload(requestID: requestID, status: status)
    }

    func recordRefusal(
        _ status: UnlockActionStatus,
        requestID: UUID,
        peer: UnlockPeerContext,
        auditWriter: CareAuditWriter
    ) async {
        await recordWithinBudget(
            .status(status),
            subject: UnlockAuditSubject(peer: peer, requestID: requestID),
            auditWriter: auditWriter
        )
    }

    func recordWithinBudget(
        _ result: BiometricUnlockAuditResult,
        subject: UnlockAuditSubject,
        auditWriter: CareAuditWriter
    ) async {
        let now = monotonicNow()
        refusalRecordTimes.removeAll { now - $0 >= Self.rateLimitWindow }
        guard refusalRecordTimes.count < Self.maxRefusalRecordsPerWindow else {
            return
        }
        refusalRecordTimes.append(now)
        let isLast = refusalRecordTimes.count == Self.maxRefusalRecordsPerWindow
        _ = await recordAudit(
            action: .biometricUnlockAttempt,
            result: result,
            subject: subject,
            note: isLast ? "next_refusals_not_recorded" : nil,
            auditWriter: auditWriter
        )
    }

    func recordAudit(
        action: HostAuditAction,
        result: BiometricUnlockAuditResult,
        subject: UnlockAuditSubject,
        note: String? = nil,
        auditWriter: CareAuditWriter
    ) async -> Bool {
        await auditWriter.record(
            auditAttempt(action, outcome: .biometricUnlock(result), subject: subject, note: note)
        )
    }

    func auditAttempt(
        _ action: HostAuditAction,
        outcome: CareAuditOutcome,
        subject: UnlockAuditSubject,
        note: String? = nil
    ) -> CareAuditAttempt {
        let refusal: String? = if case let .biometricUnlock(.status(status)) = outcome, status != .unlocked {
            status.label
        } else {
            nil
        }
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

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else {
            return false
        }
        var diff: UInt8 = 0
        for (a, b) in zip(lhs, rhs) {
            diff |= a ^ b
        }
        return diff == 0
    }
}
