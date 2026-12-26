import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine

struct HostUnlockServices {
    let passwordStore: (any HostUnlockPasswordStoring)?
    let settings: HostRemoteUnlockSettings?
    let screenLockObserver: (any HostScreenLockObserving)?
    let nonceGenerator: (@Sendable () -> Data)?
    let wakeSettleDelay: Duration
    let preReturnSettleDelay: Duration
    let unlockPollInterval: Duration
    let unlockPollAttempts: Int
    let unlockClock: any Clock<Duration>
    let monotonicNow: @Sendable () -> ContinuousClock.Instant

    init(
        passwordStore: (any HostUnlockPasswordStoring)? = nil,
        settings: HostRemoteUnlockSettings? = nil,
        screenLockObserver: (any HostScreenLockObserving)? = nil,
        nonceGenerator: (@Sendable () -> Data)? = nil,
        wakeSettleDelay: Duration = .milliseconds(150),
        preReturnSettleDelay: Duration = .milliseconds(50),
        unlockPollInterval: Duration = .milliseconds(150),
        unlockPollAttempts: Int = 20,
        unlockClock: any Clock<Duration> = ContinuousClock(),
        monotonicNow: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.passwordStore = passwordStore
        self.settings = settings
        self.screenLockObserver = screenLockObserver
        self.nonceGenerator = nonceGenerator
        self.wakeSettleDelay = wakeSettleDelay
        self.preReturnSettleDelay = preReturnSettleDelay
        self.unlockPollInterval = unlockPollInterval
        self.unlockPollAttempts = unlockPollAttempts
        self.unlockClock = unlockClock
        self.monotonicNow = monotonicNow
    }
}

struct UnlockPeerContext: Sendable {
    let sessionID: UUID
    let peerPublicKey: NoisePublicKey
    let deviceName: String

    var peerKeyFingerprint: String {
        CareAuditFormatter.peerKeyFingerprint(for: peerPublicKey)
    }
}

struct UnlockRuntimeGates: Sendable {
    let isViewOnly: Bool
    let isAccessibilityTrusted: Bool
    let unlockSessionState: HostUnlockSessionState
    let isPeerPaired: Bool
}

enum UnlockChallengeIssueOutcome: Equatable, Sendable {
    case issued(UnlockChallengePayload)
    case refused(UnlockActionStatus)
}

@MainActor
struct UnlockExecutionHooks {
    let isViewOnly: @MainActor () -> Bool
    let isAccessibilityTrusted: @MainActor () -> Bool
    let unlockSessionState: @MainActor () -> HostUnlockSessionState
    let isPeerPaired: @MainActor () async -> Bool
    let wakeDisplay: @MainActor () -> Bool
    let releaseAllInputs: @MainActor () async -> Void
    let typePassword: @MainActor (String, @MainActor () -> Bool) async -> Bool
}

struct UnlockAuditSubject {
    let deviceName: String
    let peerKeyFingerprint: String
    let sessionID: UUID?
    let requestID: UUID
}

extension UnlockAuditSubject {
    init(peer: UnlockPeerContext, requestID: UUID) {
        self.init(
            deviceName: peer.deviceName,
            peerKeyFingerprint: peer.peerKeyFingerprint,
            sessionID: peer.sessionID,
            requestID: requestID
        )
    }
}

enum LoadedUnlockPassword {
    case loaded(String)
    case failed(UnlockActionStatus)
}

struct ActiveUnlockChallenge: Equatable {
    let sessionID: UUID
    let peerPublicKeyHex: String
    let requestID: UUID
    let challengeID: UUID
    let nonce: Data
    let issuedAt: ContinuousClock.Instant

    func isAlive(at now: ContinuousClock.Instant) -> Bool {
        now - issuedAt <= .seconds(UnlockChallengePayload.challengeTTLSeconds)
    }
}

@MainActor
final class HostBiometricUnlockCoordinator {
    static let maxAttemptsPerWindow = 3
    static let maxRefusalRecordsPerWindow = 10
    static let rateLimitWindow: Duration = .seconds(60)

    let passwordStore: any HostUnlockPasswordStoring
    let settings: HostRemoteUnlockSettings
    let screenLockObserver: any HostScreenLockObserving
    let wakeSettleDelay: Duration
    let preReturnSettleDelay: Duration
    let unlockPollInterval: Duration
    let unlockPollAttempts: Int
    let unlockClock: any Clock<Duration>

    let clock: @Sendable () -> Int64
    let monotonicNow: @Sendable () -> ContinuousClock.Instant
    let nonceGenerator: @Sendable () -> Data
    var activeChallenge: ActiveUnlockChallenge?
    var attemptTimes: [ContinuousClock.Instant] = []
    var refusalRecordTimes: [ContinuousClock.Instant] = []
    var policyEpoch: UInt64 = 0
    var isEvaluationInFlight = false
    var isOpenedByPhone = false
    var hasLogFailure = false

    var isOptedIn: Bool
    var hasStoredPassword: Bool
    var hasPendingErase: Bool
    var onAutomaticErase: (() -> Void)?
    private(set) var automaticErase: Task<Void, Never>?
    private var runningErase: Task<Result<Void, HostUnlockPasswordStoreError>, Never>?

    init(
        services: HostUnlockServices,
        enableBonjour: Bool,
        clock: @escaping @Sendable () -> Int64
    ) {
        let resolvedStore = services.passwordStore
            ?? (enableBonjour ? HostUnlockPasswordStore() : InMemoryHostUnlockPasswordStore())
        let resolvedSettings = services.settings ?? .inMemory()
        passwordStore = resolvedStore
        settings = resolvedSettings
        screenLockObserver = services.screenLockObserver
            ?? (enableBonjour ? SystemScreenLockObserver() : InertScreenLockObserver())
        wakeSettleDelay = services.wakeSettleDelay
        preReturnSettleDelay = services.preReturnSettleDelay
        unlockPollInterval = services.unlockPollInterval
        unlockPollAttempts = max(1, services.unlockPollAttempts)
        unlockClock = services.unlockClock
        monotonicNow = services.monotonicNow
        self.clock = clock
        nonceGenerator = services.nonceGenerator ?? HostUnlockPasswordTyper.generateNonce
        let persistedPendingErase = resolvedSettings.isPendingErase
        let persistedOptIn = persistedPendingErase ? false : resolvedSettings.isOptedIn
        isOptedIn = persistedOptIn
        hasStoredPassword = persistedOptIn ? ((try? resolvedStore.hasStoredPassword()) ?? false) : false
        hasPendingErase = persistedPendingErase
        if persistedPendingErase {
            startAutomaticErase()
        }
    }

    var isRemoteUnlockReady: Bool {
        isOptedIn && hasStoredPassword && !hasPendingErase
    }

    func currentLockState(isScreenLocked: Bool) -> HostLockStatePayload {
        HostLockStatePayload(
            isScreenLocked: isScreenLocked,
            isRemoteUnlockEnabled: isOptedIn,
            isRemoteUnlockConfigured: hasStoredPassword
        )
    }

    func refreshConfiguredState() {
        if hasPendingErase || settings.isPendingErase {
            startAutomaticErase()
            return
        }
        guard isOptedIn else {
            hasStoredPassword = false
            return
        }
        hasStoredPassword = (try? passwordStore.hasStoredPassword()) ?? false
    }

    private func startAutomaticErase() {
        guard automaticErase == nil else {
            return
        }
        automaticErase = Task { [weak self] in
            _ = await self?.retryPendingErase()
            self?.automaticErase = nil
            self?.onAutomaticErase?()
        }
    }

    @discardableResult
    func retryPendingErase() async -> Bool {
        guard hasPendingErase || settings.isPendingErase else {
            return true
        }
        policyEpoch &+= 1
        activeChallenge = nil
        settings.setOptedIn(false)
        isOptedIn = false
        hasStoredPassword = false
        return await (try? erasePassword()) != nil
    }

    private func erasePassword() async throws(HostUnlockPasswordStoreError) {
        let erase = runningErase ?? Task { [passwordStore] in
            let result = await Task.detached { () -> Result<Void, HostUnlockPasswordStoreError> in
                do throws(HostUnlockPasswordStoreError) {
                    return try .success(passwordStore.erasePassword())
                } catch {
                    return .failure(error)
                }
            }.value
            let isLeft = if case .failure = result { true } else { false }
            settings.setPendingErase(isLeft)
            hasPendingErase = isLeft
            runningErase = nil
            return result
        }
        runningErase = erase
        try await erase.value.get()
    }

    func enableRemoteUnlock(
        password: String,
        auditWriter: CareAuditWriter
    ) async throws(HostUnlockPasswordStoreError) {
        guard !password.isEmpty else {
            throw .emptyPassword
        }
        if hasPendingErase || settings.isPendingErase {
            try await erasePassword()
        }
        try passwordStore.savePassword(password)
        policyEpoch &+= 1
        activeChallenge = nil
        settings.setOptedIn(true)
        isOptedIn = true
        hasStoredPassword = true
        let subject = UnlockAuditSubject(
            deviceName: "This Mac",
            peerKeyFingerprint: "local_owner",
            sessionID: nil,
            requestID: UUID()
        )
        _ = await recordAudit(
            action: .biometricUnlockOptIn,
            result: .enabled,
            subject: subject,
            auditWriter: auditWriter
        )
    }

    @discardableResult
    func eraseOnDisableOrRevoke(
        reason: BiometricUnlockAuditResult,
        deviceName: String,
        peerKeyFingerprint: String,
        auditWriter: CareAuditWriter
    ) async -> Bool {
        let shouldWriteAudit = isOptedIn
            || hasStoredPassword
            || hasPendingErase
            || activeChallenge != nil
            || reason == .disabled
        policyEpoch &+= 1
        activeChallenge = nil
        settings.setPendingErase(true)
        hasPendingErase = true
        settings.setOptedIn(false)
        isOptedIn = false
        hasStoredPassword = false
        let erasedCleanly = await (try? erasePassword()) != nil
        if shouldWriteAudit {
            let subject = UnlockAuditSubject(
                deviceName: deviceName,
                peerKeyFingerprint: peerKeyFingerprint,
                sessionID: nil,
                requestID: UUID()
            )
            _ = await recordAudit(
                action: .biometricUnlockErase,
                result: reason,
                subject: subject,
                auditWriter: auditWriter
            )
        }
        return erasedCleanly
    }

    func clearChallenge(forSession sessionID: UUID? = nil) {
        if let sessionID, activeChallenge?.sessionID != sessionID {
            policyEpoch &+= 1
            return
        }
        policyEpoch &+= 1
        activeChallenge = nil
    }

    func noteScreenLock(_ isLocked: Bool, isLockedNow: Bool) {
        if !isLocked {
            activeChallenge = nil
        } else if isLockedNow {
            isOpenedByPhone = false
        }
    }

    func issueChallenge(
        requestID: UUID,
        peer: UnlockPeerContext,
        gates: UnlockRuntimeGates,
        auditWriter: CareAuditWriter
    ) async -> UnlockChallengeIssueOutcome {
        if let refusal = checkChallengePreconditions(gates: gates) {
            await recordRefusal(refusal, requestID: requestID, peer: peer, auditWriter: auditWriter)
            return .refused(refusal)
        }
        let now = monotonicNow()
        guard hasAttemptLeft(at: now) else {
            await recordRefusal(.refusedRateLimited, requestID: requestID, peer: peer, auditWriter: auditWriter)
            return .refused(.refusedRateLimited)
        }
        if let keychainRefusal = verifyStoredPasswordPresence() {
            await recordRefusal(keychainRefusal, requestID: requestID, peer: peer, auditWriter: auditWriter)
            return .refused(keychainRefusal)
        }
        return await mintChallenge(requestID: requestID, peer: peer, now: now, auditWriter: auditWriter)
    }

    func evaluateApproval(
        _ approval: UnlockApprovalPayload,
        peer: UnlockPeerContext,
        hooks: UnlockExecutionHooks,
        auditWriter: CareAuditWriter
    ) async -> UnlockResultPayload {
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
        let isValid = takeChallenge(matching: approval, from: peer, now: now)
        guard hasAttemptLeft(at: now) else {
            return await refuse(
                .refusedRateLimited,
                requestID: approval.requestID,
                peer: peer,
                auditWriter: auditWriter
            )
        }
        attemptTimes.append(now)
        guard isValid else {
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
        return await runUnlock(requestID: approval.requestID, peer: peer, hooks: hooks, auditWriter: auditWriter)
    }
}
