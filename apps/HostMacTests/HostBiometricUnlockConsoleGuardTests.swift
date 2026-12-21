import CapturePipeline
import CoreGraphics
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Biometric Unlock Console, Secure Input, and Pre-Return Guard Tests")
@MainActor
struct HostBiometricUnlockConsoleGuardTests {
    @Test("SystemHostPowerControlPort parses CGSession lock, console, login-done, and Secure Input fail-closed")
    func systemPowerPortParsesSessionStateFailClosed() {
        #expect(
            SystemHostPowerControlPort.unlockSessionState(
                sessionDictionary: nil,
                secureEventInputEnabled: true
            ) == .blocked
        )
        let fullDictionary: [String: Any] = [
            "CGSSessionScreenIsLocked": true,
            kCGSessionOnConsoleKey: true,
            kCGSessionLoginDoneKey: true
        ]
        #expect(SystemHostPowerControlPort.unlockSessionState(
            sessionDictionary: fullDictionary,
            secureEventInputEnabled: true
        ).isEligibleForRemoteUnlock)
        #expect(SystemHostPowerControlPort.unlockSessionState(
            sessionDictionary: fullDictionary,
            secureEventInputEnabled: false
        ).isEligibleForRemoteUnlock == false)
        var offConsole = fullDictionary
        offConsole[kCGSessionOnConsoleKey] = false
        #expect(SystemHostPowerControlPort.unlockSessionState(
            sessionDictionary: offConsole,
            secureEventInputEnabled: true
        ).isEligibleForRemoteUnlock == false)
        var loginPending = fullDictionary
        loginPending[kCGSessionLoginDoneKey] = false
        #expect(SystemHostPowerControlPort.unlockSessionState(
            sessionDictionary: loginPending,
            secureEventInputEnabled: true
        ).isEligibleForRemoteUnlock == false)
        let unlockedConsole: [String: Any] = [
            kCGSessionOnConsoleKey: true,
            kCGSessionLoginDoneKey: true
        ]
        let unlockedState = SystemHostPowerControlPort.unlockSessionState(
            sessionDictionary: unlockedConsole,
            secureEventInputEnabled: false
        )
        #expect(unlockedState.isEligibleForRemoteUnlock == false)
        #expect(unlockedState.isUnlockedOnActiveConsole)
    }

    @Test(
        "Unlock refuses with 0 keys if console, login, or Secure Input off [control:host-unlock-console-guard]"
    )
    func unlockRefusesWhenConsoleLoginDoneOrSecureInputIsFalse() async throws {
        let secret = "Console-Guard-Secret!"
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: true,
            expectedPasswordToUnlock: secret
        )
        defer { Task { await harness.stop() } }

        _ = try await harness.awaitLockState()
        try await harness.controller.enableRemoteUnlock(password: secret)
        _ = try await harness.awaitLockState()

        try await assertChallengeAndApprovalRefused(
            on: harness,
            mutate: { $0.setOnConsole(false) },
            restore: { $0.setOnConsole(true) }
        )
        harness.clockBox.advance(by: 65)
        try await assertChallengeAndApprovalRefused(
            on: harness,
            mutate: { $0.setLoginDone(false) },
            restore: { $0.setLoginDone(true) }
        )
        harness.clockBox.advance(by: 65)
        try await assertChallengeAndApprovalRefused(
            on: harness,
            mutate: { $0.setSecureEventInputEnabled(false) },
            restore: { $0.setSecureEventInputEnabled(true) }
        )
        #expect(harness.injector.count() == 0)
    }

    @Test(
        "Async unlock clearing during pre-Return settle aborts before Return [control:host-unlock-prereturn-guard]"
    )
    func asyncUnlockClearingBeforeReturnAbortsBeforePostingReturn() async {
        let secret = "Race-Secret!"
        let lockedState = Mutex(true)
        let settleEntered = Mutex(false)
        let injector = UnlockRaceHIDInjector(triggerAfterUnicodeCount: secret.unicodeScalars.count) {
            Task { @MainActor in
                lockedState.withLock { $0 = false }
            }
        }
        let typed = await HostUnlockPasswordTyper.typeLoginPassword(
            secret,
            using: injector,
            preReturnSettleDelay: .milliseconds(50),
            settle: { _ in
                settleEntered.withLock { $0 = true }
                await Task.yield()
            },
            isStillAuthorized: { lockedState.withLock { $0 } }
        )
        #expect(settleEntered.withLock { $0 })
        #expect(typed == false)
        #expect(injector.hasReturnKey() == false)

        let cancelledInjector = UnlockRaceHIDInjector(triggerAfterUnicodeCount: 99, onTrigger: {})
        let cancelSettleEntered = Mutex(false)
        let cancelledTask = Task { @MainActor in
            await HostUnlockPasswordTyper.typeLoginPassword(
                secret,
                using: cancelledInjector,
                preReturnSettleDelay: .milliseconds(50),
                settle: { _ in
                    cancelSettleEntered.withLock { $0 = true }
                    withUnsafeCurrentTask { $0?.cancel() }
                },
                isStillAuthorized: { true }
            )
        }
        #expect(await cancelledTask.value == false)
        #expect(cancelSettleEntered.withLock { $0 })
        #expect(cancelledInjector.unicodeCount() == secret.unicodeScalars.count)
        #expect(cancelledInjector.hasReturnKey() == false)
    }

    @Test("Coordinator aborts before Return when screen unlocks or console switches during settle")
    func coordinatorAbortsBeforeReturnOnMidSettleGateLoss() async throws {
        try await assertCoordinatorAbortsBeforeReturn { state in
            state.isScreenLocked = false
            state.isSecureEventInputEnabled = false
        }
        try await assertCoordinatorAbortsBeforeReturn { state in
            state.isOnConsole = false
        }
    }

    @Test("Unlock verification refuses unlocked status when console ownership drops after typing")
    func pollRefusesUnlockedWhenConsoleOwnershipDrops() async throws {
        let setup = try await makeIssuedCoordinatorSetup(
            secret: "Console-Drop-Secret!",
            preReturnSettleDelay: .zero,
            pollAttempts: 2
        )
        let sessionState = Mutex(Self.eligibleSessionState)
        let hooks = UnlockExecutionHooks(
            isViewOnly: { false },
            isAccessibilityTrusted: { true },
            unlockSessionState: { sessionState.withLock { $0 } },
            isPeerPaired: { true },
            wakeDisplay: { true },
            releaseAllInputs: {},
            typePassword: { _, _ in
                sessionState.withLock { $0 = .blocked }
                return true
            }
        )
        let result = await setup.coordinator.evaluateApproval(
            setup.approval,
            peer: setup.peer,
            hooks: hooks,
            auditWriter: setup.auditWriter
        )
        #expect(result == UnlockResultPayload(requestID: setup.requestID, status: .failedUnlockDidNotClear))
    }

    private func assertChallengeAndApprovalRefused(
        on harness: BiometricUnlockTestHarness,
        mutate: (UnlockTestPowerPort) -> Void,
        restore: (UnlockTestPowerPort) -> Void
    ) async throws {
        mutate(harness.powerPort)
        let challengeID = UUID()
        let directResult = try await harness.sendAndAwaitUnlockResult(.requestUnlockChallenge(requestID: challengeID))
        #expect(directResult == UnlockResultPayload(requestID: challengeID, status: .refusedNotLocked))
        #expect(harness.injector.count() == 0)

        restore(harness.powerPort)
        let approvalID = UUID()
        let challenge = try await harness.requestChallenge(requestID: approvalID)
        mutate(harness.powerPort)
        let approval = try UnlockApprovalPayload(
            requestID: approvalID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        )
        let approvalResult = try await harness.sendAndAwaitUnlockResult(.submitUnlockApproval(approval))
        #expect(approvalResult == UnlockResultPayload(requestID: approvalID, status: .refusedNotLocked))
        #expect(harness.injector.count() == 0)
        restore(harness.powerPort)
    }

    private func assertCoordinatorAbortsBeforeReturn(
        mutateDuringSettle: @escaping @Sendable (inout MutableUnlockSessionFields) -> Void
    ) async throws {
        let secret = "Mid-Settle-Secret!"
        let setup = try await makeIssuedCoordinatorSetup(
            secret: secret,
            preReturnSettleDelay: .milliseconds(50),
            pollAttempts: 1
        )
        let sessionBox = Mutex(MutableUnlockSessionFields())
        let injector = UnlockRaceHIDInjector(triggerAfterUnicodeCount: secret.unicodeScalars.count) {}
        let releaseCount = Mutex(0)
        let hooks = UnlockExecutionHooks(
            isViewOnly: { false },
            isAccessibilityTrusted: { true },
            unlockSessionState: { sessionBox.withLock(\.snapshot) },
            isPeerPaired: { true },
            wakeDisplay: { true },
            releaseAllInputs: { releaseCount.withLock { $0 += 1 } },
            typePassword: { password, isStillAuthorized in
                await HostUnlockPasswordTyper.typeLoginPassword(
                    password,
                    using: injector,
                    preReturnSettleDelay: setup.coordinator.preReturnSettleDelay,
                    settle: { _ in sessionBox.withLock { mutateDuringSettle(&$0) } },
                    isStillAuthorized: isStillAuthorized
                )
            }
        )
        let result = await setup.coordinator.evaluateApproval(
            setup.approval,
            peer: setup.peer,
            hooks: hooks,
            auditWriter: setup.auditWriter
        )
        #expect(result == UnlockResultPayload(requestID: setup.requestID, status: .refusedNotLocked))
        #expect(injector.hasReturnKey() == false)
        #expect(releaseCount.withLock { $0 } == 2)
    }

    private static let eligibleSessionState = HostUnlockSessionState(
        isScreenLocked: true,
        isOnConsole: true,
        isLoginDone: true,
        isSecureEventInputEnabled: true
    )

    private func makeIssuedCoordinatorSetup(
        secret: String,
        preReturnSettleDelay: Duration,
        pollAttempts: Int
    ) async throws -> IssuedCoordinatorSetup {
        let store = InMemoryHostUnlockPasswordStore()
        let auditWriter = CareAuditWriter(auditLog: InMemoryCareAuditLog())
        let coordinator = HostBiometricUnlockCoordinator(
            services: HostUnlockServices(
                passwordStore: store,
                settings: .inMemory(),
                screenLockObserver: InertScreenLockObserver(),
                wakeSettleDelay: .zero,
                preReturnSettleDelay: preReturnSettleDelay,
                unlockPollInterval: .zero,
                unlockPollAttempts: pollAttempts
            ),
            enableBonjour: false,
            clock: { 1_800_000_000 }
        )
        try await coordinator.enableRemoteUnlock(password: secret, auditWriter: auditWriter)
        let peer = UnlockPeerContext(
            sessionID: UUID(),
            peerPublicKey: NoisePrivateKey().publicKey,
            deviceName: "iPhone"
        )
        let requestID = UUID()
        let issued = await coordinator.issueChallenge(
            requestID: requestID,
            peer: peer,
            gates: UnlockRuntimeGates(
                isViewOnly: false,
                isAccessibilityTrusted: true,
                unlockSessionState: Self.eligibleSessionState,
                isPeerPaired: true
            ),
            auditWriter: auditWriter
        )
        guard case let .issued(challenge) = issued else {
            throw ProtocolError.truncatedFrame
        }
        let approval = try UnlockApprovalPayload(
            requestID: requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        )
        return IssuedCoordinatorSetup(
            coordinator: coordinator,
            peer: peer,
            auditWriter: auditWriter,
            requestID: requestID,
            approval: approval
        )
    }
}

private struct IssuedCoordinatorSetup {
    let coordinator: HostBiometricUnlockCoordinator
    let peer: UnlockPeerContext
    let auditWriter: CareAuditWriter
    let requestID: UUID
    let approval: UnlockApprovalPayload
}

final class UnlockTestPowerPort: HostPowerControlPort {
    private struct State {
        var locked: Bool
        var onConsole = true
        var loginDone = true
        var secureEventInputOverride: Bool?
        var wakeCalls = 0
    }

    private let state: Mutex<State>
    init(initialLocked: Bool) { state = Mutex(State(locked: initialLocked)) }
    func setScreenLocked(_ locked: Bool) { state.withLock { $0.locked = locked } }
    func setOnConsole(_ onConsole: Bool) { state.withLock { $0.onConsole = onConsole } }
    func setLoginDone(_ loginDone: Bool) { state.withLock { $0.loginDone = loginDone } }
    func setSecureEventInputEnabled(_ enabled: Bool) { state.withLock { $0.secureEventInputOverride = enabled } }
    func wakeCallCount() -> Int { state.withLock(\.wakeCalls) }

    func lockScreen() -> Bool {
        state.withLock {
            $0.locked = true
            return true
        }
    }

    func isScreenLocked() -> Bool { state.withLock(\.locked) }
    func isSecureEventInputEnabled() -> Bool { state.withLock { $0.secureEventInputOverride ?? $0.locked } }

    func unlockSessionState() -> HostUnlockSessionState {
        state.withLock {
            HostUnlockSessionState(
                isScreenLocked: $0.locked,
                isOnConsole: $0.onConsole,
                isLoginDone: $0.loginDone,
                isSecureEventInputEnabled: $0.secureEventInputOverride ?? $0.locked
            )
        }
    }

    func wakeDisplayForUnlock() -> Bool {
        state.withLock {
            $0.wakeCalls += 1
            return true
        }
    }

    func canSleepSystem() -> Bool { true }
    func sleepSystem() -> Bool { true }
}

private struct MutableUnlockSessionFields {
    var isScreenLocked = true
    var isOnConsole = true
    var isLoginDone = true
    var isSecureEventInputEnabled = true

    var snapshot: HostUnlockSessionState {
        HostUnlockSessionState(
            isScreenLocked: isScreenLocked,
            isOnConsole: isOnConsole,
            isLoginDone: isLoginDone,
            isSecureEventInputEnabled: isSecureEventInputEnabled
        )
    }
}

private final class UnlockRaceHIDInjector: HIDEventInjector, Sendable {
    private struct State {
        var actions: [InjectedHIDAction] = []
        var unicodeCount = 0
    }

    private let state = Mutex(State())
    private let triggerAfterUnicodeCount: Int
    private let onTrigger: @Sendable () -> Void

    init(triggerAfterUnicodeCount: Int, onTrigger: @escaping @Sendable () -> Void) {
        self.triggerAfterUnicodeCount = triggerAfterUnicodeCount
        self.onTrigger = onTrigger
    }

    func inject(_ action: InjectedHIDAction) throws(InputEngineError) {
        let shouldTrigger = state.withLock { current -> Bool in
            current.actions.append(action)
            if case .unicodeText = action {
                current.unicodeCount += 1
                return current.unicodeCount == triggerAfterUnicodeCount
            }
            return false
        }
        if shouldTrigger {
            onTrigger()
        }
    }

    func unicodeCount() -> Int {
        state.withLock(\.unicodeCount)
    }

    func hasReturnKey() -> Bool {
        state.withLock { current in
            current.actions.contains { action in
                if case let .key(scancode, _, _) = action {
                    return scancode == HostUnlockPasswordTyper.returnKeyScancode
                }
                return false
            }
        }
    }
}
