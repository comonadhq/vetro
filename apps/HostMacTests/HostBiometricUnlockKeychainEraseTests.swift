import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Security
import Synchronization
import Testing
@testable import VetroHost

@Suite("Host Biometric Unlock Dual-Keychain and Pending-Erase Tests")
@MainActor
struct HostBiometricUnlockKeychainEraseTests {
    @Test(
        "An erase tries both Keychains and reports each failed delete [control:host-unlock-dual-keychain-erase]"
    )
    func eraseTriesBothKeychains() throws {
        let keychain = SimulatedDualKeychain()
        let store = HostUnlockPasswordStore(backend: keychain.makeBackend())
        let failure = HostUnlockPasswordStoreError.keychainUnavailable(
            "Could not erase unlock secret from the Mac Keychain"
        )
        func saveInBoth() {
            for partition in SimulatedDualKeychain.Partition.allCases {
                keychain.put(Data("Secret!".utf8), for: .unlockPassword, in: partition)
            }
        }

        saveInBoth()
        try store.erasePassword()
        #expect(keychain.partitions(holding: .unlockPassword).isEmpty)

        saveInBoth()
        keychain.setDeleteStatus(errSecInteractionNotAllowed, in: .login)
        #expect(throws: failure) { try store.erasePassword() }
        #expect(keychain.partitions(holding: .unlockPassword) == [.login])

        saveInBoth()
        keychain.setDeleteStatus(nil, in: .login)
        keychain.setDeleteStatus(errSecInteractionNotAllowed, in: .dataProtection)
        #expect(throws: failure) { try store.erasePassword() }
        #expect(keychain.partitions(holding: .unlockPassword) == [.dataProtection])
    }

    @Test("An erase never reads the password, so macOS has no reason to ask [control:host-erase-reads-no-secret]")
    func eraseReadsNoSecret() throws {
        let keychain = SimulatedDualKeychain(hasEntitlement: false)
        let store = HostUnlockPasswordStore(backend: keychain.makeBackend())
        keychain.put(Data("Secret!".utf8), for: .unlockPassword, in: .login)

        try store.erasePassword()

        #expect(keychain.partitions(holding: .unlockPassword).isEmpty)
        #expect(keychain.secretReads == 0)
    }

    @Test(
        "An erase that fails keeps the marker of the moved copy [control:host-erase-keeps-marker]",
        arguments: [true, false]
    )
    func failedEraseKeepsTheMarker(hasEntitlement: Bool) {
        let keychain = SimulatedDualKeychain(hasEntitlement: hasEntitlement)
        let store = HostUnlockPasswordStore(backend: keychain.makeBackend())
        let marker = SimulatedDualKeychain.markerByte
        keychain.putMarker(for: .unlockPassword)
        keychain.put(Data("Secret!".utf8), for: .unlockPassword, in: .dataProtection)
        if hasEntitlement {
            keychain.setDeleteStatus(errSecInteractionNotAllowed, in: .dataProtection)
        } else {
            keychain.setLookupStatus(errSecAuthFailed, in: .login)
        }

        #expect(throws: HostUnlockPasswordStoreError.self) { try store.erasePassword() }

        #expect(keychain.data(for: .unlockPassword, in: .login) == marker)
        #expect(keychain.partitions(holding: .unlockPassword) == [.login, .dataProtection])
    }

    @Test(
        "An erase that nobody started leaves the main thread free [control:host-erase-off-main]",
        .timeLimit(.minutes(1))
    )
    func automaticEraseLeavesTheMainThreadFree() async {
        let store = SlowEraseStore()
        let settings = HostRemoteUnlockSettings.inMemory()
        settings.setPendingErase(true)

        let coordinator = HostBiometricUnlockCoordinator(
            services: HostUnlockServices(passwordStore: store, settings: settings),
            enableBonjour: false,
            clock: { 1_800_000_000 }
        )
        coordinator.refreshConfiguredState()
        #expect(coordinator.hasPendingErase)
        let personsRetry = Task { await coordinator.retryPendingErase() }
        await Task.yield()
        store.finish.signal()
        await coordinator.automaticErase?.value
        #expect(await personsRetry.value)

        #expect(!coordinator.hasPendingErase)
        #expect(!settings.isPendingErase)
        #expect(store.eraseCount.withLock { $0 } == 1)
    }

    @Test("While an erase runs, no page says that the password is gone [control:host-erase-runs-words]")
    func runningEraseIsNotDone() async throws {
        let store = SlowEraseStore()
        let suiteName = "uk.co.comonad.vetro.host.test-host-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { removePrivateTestDefaults(defaults, suiteName: suiteName) }
        let controller = makeController(store: store, defaults: defaults)

        let turnOff = Task { await controller.disableRemoteUnlock() }
        try await waitUntilMain { store.isErasing.withLock { $0 } }
        controller.syncBiometricUnlockState()
        let duringErase = RemoteUnlockSection.statusPresentation(for: controller.biometricUnlock)
        store.finish.signal()
        #expect(await turnOff.value)

        #expect(duringErase.isWarning)
        #expect(!RemoteUnlockSection.statusPresentation(for: controller.biometricUnlock).isWarning)
    }

    @Test(
        "Failed Keychain erase on disable or revoke retries after restart [control:host-unlock-pending-erase-retry]"
    )
    func failedEraseRetriesAcrossCoordinatorRestarts() async throws {
        try await assertPendingEraseRetriesAcrossRestart(reason: .disabled)
        try await assertPendingEraseRetriesAcrossRestart(reason: .erasedOnRevoke)
    }

    @Test(
        "Settings shows pending-erase warning instead of no-password copy [control:host-unlock-pending-erase-ui]"
    )
    func pendingEraseSettingsShowsWarningInsteadOfNoPasswordClaim() async throws {
        let secret = "Settings-Warning-Secret!"
        let suiteName = "uk.co.comonad.vetro.host.test-host-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { removePrivateTestDefaults(defaults, suiteName: suiteName) }

        let store = InMemoryHostUnlockPasswordStore()
        let firstController = makeController(store: store, defaults: defaults)
        try await firstController.enableRemoteUnlock(password: secret)
        store.setEraseError(.keychainUnavailable("Keychain locked"))
        let firstErased = await firstController.disableRemoteUnlock()
        #expect(firstErased == false)
        #expect(firstController.biometricUnlock.hasPendingErase)
        #expect(firstController.biometricUnlock.isReady == false)

        let immediatePresentation = RemoteUnlockSection.statusPresentation(for: firstController.biometricUnlock)
        #expect(immediatePresentation.isWarning)
        #expect(immediatePresentation.glyphSystemImage == "exclamationmark.triangle.fill")
        #expect(immediatePresentation.showsRetryEraseAction)
        #expect(immediatePresentation.subtitle.contains("still in the Keychain"))
        #expect(immediatePresentation.subtitle.contains("stores no login password") == false)
        #expect(immediatePresentation.noticeMessage != nil)

        let relaunchedController = makeController(store: store, defaults: defaults)
        #expect(relaunchedController.biometricUnlock.hasPendingErase)
        #expect(relaunchedController.biometricUnlock.lastErrorMessage == nil)
        let relaunchedPresentation = RemoteUnlockSection.statusPresentation(for: relaunchedController.biometricUnlock)
        #expect(relaunchedPresentation.isWarning)
        #expect(relaunchedPresentation.showsRetryEraseAction)
        #expect(relaunchedPresentation.subtitle.contains("still in the Keychain"))
        #expect(relaunchedPresentation.subtitle.contains("stores no login password") == false)
        #expect(relaunchedPresentation.noticeMessage != nil)

        store.setEraseError(nil)
        let retried = await relaunchedController.retryPendingUnlockPasswordErase()
        #expect(retried)
        #expect(try store.loadPassword() == nil)
        #expect(relaunchedController.biometricUnlock.hasPendingErase == false)
        #expect(relaunchedController.biometricUnlock.lastErrorMessage == nil)
        #expect(defaults.bool(forKey: HostRemoteUnlockSettings.pendingEraseKey) == false)

        let clearedPresentation = RemoteUnlockSection.statusPresentation(for: relaunchedController.biometricUnlock)
        #expect(clearedPresentation.isWarning == false)
        #expect(clearedPresentation.showsRetryEraseAction == false)
        #expect(clearedPresentation.noticeMessage == nil)
        #expect(clearedPresentation.subtitle.hasPrefix("Off. "))
        #expect(clearedPresentation.subtitle.hasSuffix("This Mac stores no login password."))
    }

    @Test("refreshConfiguredState and enableRemoteUnlock enforce pending-erase cleanup before re-enabling")
    func pendingEraseBlocksReenableUntilKeychainDeleteSucceedsAndClearsStaleNotice() async throws {
        let secret = "Pending-Retry-Secret!"
        let suiteName = "uk.co.comonad.vetro.host.test-host-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { removePrivateTestDefaults(defaults, suiteName: suiteName) }

        let store = InMemoryHostUnlockPasswordStore()
        let controller = makeController(store: store, defaults: defaults)
        try await controller.enableRemoteUnlock(password: secret)

        store.setEraseError(.keychainUnavailable("Keychain locked"))
        _ = await controller.disableRemoteUnlock()
        #expect(controller.biometricUnlock.hasPendingErase)
        #expect(controller.biometricUnlock.lastErrorMessage != nil)

        await #expect(throws: HostUnlockPasswordStoreError.keychainUnavailable("Keychain locked")) {
            try await controller.enableRemoteUnlock(password: "Replacement-Secret!")
        }
        #expect(controller.biometricUnlock.isEnabled == false)
        #expect(controller.biometricUnlock.hasPendingErase)
        #expect(try store.loadPassword() == secret)

        store.setEraseError(nil)
        controller.unlockCoordinator.refreshConfiguredState()
        await controller.unlockCoordinator.automaticErase?.value
        #expect(try store.loadPassword() == nil)
        #expect(controller.biometricUnlock.hasPendingErase == false)
        #expect(controller.biometricUnlock.lastErrorMessage == nil)
    }

    private func assertPendingEraseRetriesAcrossRestart(reason: BiometricUnlockAuditResult) async throws {
        let secret = "Transient-Erase-Secret!"
        let suiteName = "uk.co.comonad.vetro.host.test-host-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { removePrivateTestDefaults(defaults, suiteName: suiteName) }

        let store = InMemoryHostUnlockPasswordStore()
        let auditWriter = CareAuditWriter(auditLog: InMemoryCareAuditLog())
        let firstCoordinator = makeCoordinator(store: store, defaults: defaults)
        try await firstCoordinator.enableRemoteUnlock(password: secret, auditWriter: auditWriter)
        #expect(try store.loadPassword() == secret)

        store.setEraseError(.keychainUnavailable("Keychain locked"))
        let firstErase = await firstCoordinator.eraseOnDisableOrRevoke(
            reason: reason,
            deviceName: "Paired iPhone",
            peerKeyFingerprint: "fp-test",
            auditWriter: auditWriter
        )
        #expect(firstErase == false)
        #expect(firstCoordinator.isOptedIn == false)
        #expect(firstCoordinator.hasPendingErase)
        #expect(defaults.bool(forKey: HostRemoteUnlockSettings.pendingEraseKey))
        #expect(try store.loadPassword() == secret)

        let secondCoordinator = makeCoordinator(store: store, defaults: defaults)
        await secondCoordinator.automaticErase?.value
        #expect(secondCoordinator.isOptedIn == false)
        #expect(secondCoordinator.hasPendingErase)
        #expect(defaults.bool(forKey: HostRemoteUnlockSettings.pendingEraseKey))
        #expect(try store.loadPassword() == secret)

        let peer = SessionPeer(
            sessionID: UUID(),
            peerPublicKey: NoisePrivateKey().publicKey,
            deviceName: "Paired iPhone"
        )
        let challengeOutcome = await secondCoordinator.issueChallenge(
            requestID: UUID(),
            peer: peer,
            gates: UnlockRuntimeGates(
                isViewOnly: false,
                isAccessibilityTrusted: true,
                unlockSessionState: HostUnlockSessionState(
                    isScreenLocked: true,
                    isOnConsole: true,
                    isLoginDone: true,
                    isSecureEventInputEnabled: true
                ),
                isPeerPaired: true
            ),
            auditWriter: auditWriter
        )
        #expect(challengeOutcome == .refused(.refusedNotOptedIn))

        store.setEraseError(nil)
        let thirdCoordinator = makeCoordinator(store: store, defaults: defaults)
        await thirdCoordinator.automaticErase?.value
        #expect(thirdCoordinator.isOptedIn == false)
        #expect(thirdCoordinator.hasPendingErase == false)
        #expect(defaults.bool(forKey: HostRemoteUnlockSettings.pendingEraseKey) == false)
        #expect(try store.loadPassword() == nil)
    }

    private func makeCoordinator(
        store: InMemoryHostUnlockPasswordStore,
        defaults: UserDefaults
    ) -> HostBiometricUnlockCoordinator {
        HostBiometricUnlockCoordinator(
            services: HostUnlockServices(
                passwordStore: store,
                settings: HostRemoteUnlockSettings(defaults: defaults),
                screenLockObserver: InertScreenLockObserver(),
                wakeSettleDelay: .zero,
                preReturnSettleDelay: .zero,
                unlockPollInterval: .zero,
                unlockPollAttempts: 1
            ),
            enableBonjour: false,
            clock: { 1_800_000_000 }
        )
    }

    private func makeController(
        store: any HostUnlockPasswordStoring,
        defaults: UserDefaults
    ) -> HostSessionController {
        HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            revokeMarkStore: InMemoryRevokeMarkStore(),
            tailnetSettings: makePrivateHostTailnetSettings(),
            powerServices: HostPowerServices(
                powerControlPort: UnlockTestPowerPort(initialLocked: false)
            ),
            careServices: HostCareServices(auditLog: InMemoryCareAuditLog()),
            unlockServices: HostUnlockServices(
                passwordStore: store,
                settings: HostRemoteUnlockSettings(defaults: defaults),
                screenLockObserver: InertScreenLockObserver(),
                wakeSettleDelay: .zero,
                preReturnSettleDelay: .zero,
                unlockPollInterval: .zero,
                unlockPollAttempts: 1
            )
        )
    }
}

private final class SlowEraseStore: HostUnlockPasswordStoring {
    let finish = DispatchSemaphore(value: 0)
    let eraseCount = Mutex(0)
    let isErasing = Mutex(false)

    func hasStoredPassword() throws(HostUnlockPasswordStoreError) -> Bool {
        true
    }

    func loadPassword() throws(HostUnlockPasswordStoreError) -> String? {
        nil
    }

    func savePassword(_: String) throws(HostUnlockPasswordStoreError) {}

    func erasePassword() throws(HostUnlockPasswordStoreError) {
        isErasing.withLock { $0 = true }
        _ = finish.wait(timeout: .now() + 5)
        eraseCount.withLock { $0 += 1 }
    }
}
