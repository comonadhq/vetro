import CoreProtocol
import Foundation

extension HostBiometricUnlockCoordinator {
    func mintChallenge(
        requestID: UUID,
        peer: UnlockPeerContext,
        now: Int64,
        auditWriter: CareAuditWriter
    ) async -> UnlockChallengeIssueOutcome {
        let nonce = nonceGenerator()
        let expiresAt = UInt64(max(0, now)) &+ UnlockChallengePayload.challengeTTLSeconds
        let challengeID = UUID()
        guard let payload = try? UnlockChallengePayload(
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            expiresAtUnixSeconds: expiresAt
        ) else {
            await recordAttemptStatus(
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
                && now >= 0
                && UInt64(now) <= existing.expiresAtUnixSeconds
        } else {
            false
        }
        activeChallenge = ActiveUnlockChallenge(
            sessionID: peer.sessionID,
            peerPublicKeyHex: peer.peerPublicKey.hexString,
            requestID: requestID,
            challengeID: challengeID,
            nonce: nonce,
            expiresAtUnixSeconds: expiresAt
        )
        if !isReplacingSameSession {
            let subject = UnlockAuditSubject(
                deviceName: peer.deviceName,
                peerKeyFingerprint: peer.peerKeyFingerprint,
                sessionID: peer.sessionID,
                requestID: requestID
            )
            _ = await recordAudit(
                action: .biometricUnlockAttempt,
                result: .challengeIssued,
                subject: subject,
                auditWriter: auditWriter
            )
        }
        return .issued(payload)
    }

    func verifyGatesAndRunUnlock(hooks: UnlockExecutionHooks) async -> UnlockActionStatus {
        let startEpoch = policyEpoch
        if let syncRefusal = checkLiveApprovalGates(hooks: hooks, expectedEpoch: startEpoch) {
            return syncRefusal
        }
        guard await hooks.isPeerPaired() else {
            return .refusedNotOptedIn
        }
        if let postPairRefusal = checkLiveApprovalGates(hooks: hooks, expectedEpoch: startEpoch) {
            return postPairRefusal
        }
        return await executeWakeTypeAndVerify(expectedEpoch: startEpoch, hooks: hooks)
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

    func consumeMatchingChallenge(
        approval: UnlockApprovalPayload,
        peer: UnlockPeerContext,
        now: Int64
    ) -> Bool {
        guard let current = activeChallenge else {
            return false
        }
        let matchesChallenge = current.sessionID == peer.sessionID
            && current.peerPublicKeyHex == peer.peerPublicKey.hexString
            && current.requestID == approval.requestID
            && current.challengeID == approval.challengeID
            && Self.constantTimeEqual(current.nonce, approval.nonce)
        let isUnexpired = now >= 0 && UInt64(now) <= current.expiresAtUnixSeconds
        if !isUnexpired || matchesChallenge {
            activeChallenge = nil
        }
        return matchesChallenge && isUnexpired
    }

    func pruneRateLimitWindow(now: Int64) {
        attemptTimestamps.removeAll { now - $0 >= Self.rateLimitWindowSeconds }
    }

    func finishAttempt(
        _ status: UnlockActionStatus,
        requestID: UUID,
        peer: UnlockPeerContext,
        auditWriter: CareAuditWriter
    ) async -> UnlockResultPayload {
        await recordAttemptStatus(status, requestID: requestID, peer: peer, auditWriter: auditWriter)
        return UnlockResultPayload(requestID: requestID, status: status)
    }

    func recordAttemptStatus(
        _ status: UnlockActionStatus,
        requestID: UUID,
        peer: UnlockPeerContext,
        auditWriter: CareAuditWriter
    ) async {
        let subject = UnlockAuditSubject(
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            sessionID: peer.sessionID,
            requestID: requestID
        )
        _ = await recordAudit(
            action: .biometricUnlockAttempt,
            result: .status(status),
            subject: subject,
            auditWriter: auditWriter
        )
    }

    func recordAudit(
        action: HostAuditAction,
        result: BiometricUnlockAuditResult,
        subject: UnlockAuditSubject,
        auditWriter: CareAuditWriter
    ) async -> Bool {
        let denials: [CareAuditDenial] = switch result {
        case let .status(status) where status != .unlocked:
            [CareAuditDenial(path: nil, reason: status.label)]
        case .status, .challengeIssued, .enabled, .disabled, .erasedOnRevoke:
            []
        }
        let attempt = CareAuditAttempt(
            deviceName: subject.deviceName,
            peerKeyFingerprint: subject.peerKeyFingerprint,
            sessionID: subject.sessionID,
            requestID: subject.requestID,
            previewID: nil,
            auditAction: action,
            denials: denials,
            outcome: .biometricUnlock(result)
        )
        return await auditWriter.record(attempt)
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
