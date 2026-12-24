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
        "Data Protection delete also deletes legacy Keychain item [control:host-unlock-dual-keychain-erase]"
    )
    func dataProtectionDeleteAlsoDeletesLegacyKeychainItem() throws {
        let keychain = SimulatedDualKeychain()
        let legacyBackend = SystemKeychainRecordBackend(
            useDataProtectionKeychain: false,
            environment: [:],
            processEnvironment: [:],
            operations: keychain.operations
        )
        let dataProtectionBackend = SystemKeychainRecordBackend(
            useDataProtectionKeychain: true,
            environment: [:],
            processEnvironment: [:],
            operations: keychain.operations
        )
        let legacyStore = HostUnlockPasswordStore(backend: legacyBackend)
        let dataProtectionStore = HostUnlockPasswordStore(backend: dataProtectionBackend)

        try legacyStore.savePassword("Legacy-Upgrade-Secret!")
        #expect(try legacyStore.loadPassword() == "Legacy-Upgrade-Secret!")
        #expect(try dataProtectionStore.loadPassword() == nil)

        try dataProtectionStore.erasePassword()
        #expect(try legacyStore.loadPassword() == nil)
        #expect(try dataProtectionStore.loadPassword() == nil)
        #expect(keychain.recordedDeletedPartitions() == [true, false])

        try legacyStore.savePassword("Legacy-Both-Secret!")
        try dataProtectionStore.savePassword("DP-Both-Secret!")
        try dataProtectionStore.erasePassword()
        #expect(try legacyStore.loadPassword() == nil)
        #expect(try dataProtectionStore.loadPassword() == nil)

        try legacyStore.savePassword("Legacy-Error-Secret!")
        keychain.setDeleteStatus(errSecInteractionNotAllowed, useDataProtection: false)
        #expect(throws: HostUnlockPasswordStoreError.keychainUnavailable(
            "Could not erase unlock secret from the Mac Keychain"
        )) {
            try dataProtectionStore.erasePassword()
        }
        keychain.setDeleteStatus(nil, useDataProtection: false)

        try legacyStore.savePassword("Legacy-With-DP-Error!")
        try dataProtectionStore.savePassword("DP-Error-Secret!")
        keychain.setDeleteStatus(errSecInteractionNotAllowed, useDataProtection: true)
        #expect(throws: HostUnlockPasswordStoreError.keychainUnavailable(
            "Could not erase unlock secret from the Mac Keychain"
        )) {
            try dataProtectionStore.erasePassword()
        }
        #expect(try legacyStore.loadPassword() == nil)
        #expect(try dataProtectionStore.loadPassword() == "DP-Error-Secret!")

        keychain.setDeleteStatus(errSecMissingEntitlement, useDataProtection: true)
        try legacyStore.savePassword("Legacy-Entitlement-Error!")
        #expect(throws: HostUnlockPasswordStoreError.keychainUnavailable(
            "Could not erase unlock secret from the Mac Keychain"
        )) {
            try dataProtectionStore.erasePassword()
        }
        #expect(try legacyStore.loadPassword() == nil)
        #expect(try dataProtectionStore.loadPassword() == "DP-Error-Secret!")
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
        #expect(immediatePresentation.subtitle.contains("pending Keychain erase"))
        #expect(immediatePresentation.subtitle.contains("stores no login password") == false)
        #expect(immediatePresentation.noticeMessage != nil)

        let relaunchedController = makeController(store: store, defaults: defaults)
        #expect(relaunchedController.biometricUnlock.hasPendingErase)
        #expect(relaunchedController.biometricUnlock.lastErrorMessage == nil)
        let relaunchedPresentation = RemoteUnlockSection.statusPresentation(for: relaunchedController.biometricUnlock)
        #expect(relaunchedPresentation.isWarning)
        #expect(relaunchedPresentation.showsRetryEraseAction)
        #expect(relaunchedPresentation.subtitle.contains("pending Keychain erase"))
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
        #expect(clearedPresentation.subtitle == "Off. This Mac stores no login password.")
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
        controller.syncBiometricUnlockState()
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
        #expect(secondCoordinator.isOptedIn == false)
        #expect(secondCoordinator.hasPendingErase)
        #expect(defaults.bool(forKey: HostRemoteUnlockSettings.pendingEraseKey))
        #expect(try store.loadPassword() == secret)

        let peer = UnlockPeerContext(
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
        store: InMemoryHostUnlockPasswordStore,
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

private final class SimulatedDualKeychain: Sendable {
    private struct BucketKey: Hashable {
        let useDataProtection: Bool
        let service: String
        let account: String
    }

    private struct State {
        var items: [BucketKey: Data] = [:]
        var deleteStatusByPartition: [Bool: OSStatus] = [:]
        var deletedPartitions: [Bool] = []
    }

    private let state = Mutex(State())

    func setDeleteStatus(_ status: OSStatus?, useDataProtection: Bool) {
        state.withLock { $0.deleteStatusByPartition[useDataProtection] = status }
    }

    func recordedDeletedPartitions() -> [Bool] {
        state.withLock(\.deletedPartitions)
    }

    var operations: SecurityKeychainOperations {
        SecurityKeychainOperations(
            copyMatching: { query, result in
                guard let key = Self.bucketKey(from: query) else {
                    return errSecParam
                }
                let dict = query as NSDictionary
                let returnData = (dict[kSecReturnData as String] as? Bool) == true
                return self.state.withLock { current in
                    guard let data = current.items[key] else {
                        return SecurityKeychainOperations.statusItemNotFound
                    }
                    if returnData {
                        result?.pointee = NSMutableData(data: data)
                    }
                    return SecurityKeychainOperations.statusSuccess
                }
            },
            update: { query, attributes in
                guard let key = Self.bucketKey(from: query),
                      let dict = attributes as? [String: Any],
                      let data = dict[kSecValueData as String] as? Data
                else {
                    return errSecParam
                }
                return self.state.withLock { current in
                    guard current.items[key] != nil else {
                        return SecurityKeychainOperations.statusItemNotFound
                    }
                    current.items[key] = data
                    return SecurityKeychainOperations.statusSuccess
                }
            },
            add: { attributes, _ in
                guard let key = Self.bucketKey(from: attributes),
                      let dict = attributes as? [String: Any],
                      let data = dict[kSecValueData as String] as? Data
                else {
                    return errSecParam
                }
                return self.state.withLock { current in
                    if current.items[key] != nil {
                        return errSecDuplicateItem
                    }
                    current.items[key] = data
                    return SecurityKeychainOperations.statusSuccess
                }
            },
            delete: { query in
                guard let key = Self.bucketKey(from: query) else {
                    return errSecParam
                }
                return self.state.withLock { current in
                    current.deletedPartitions.append(key.useDataProtection)
                    if let injected = current.deleteStatusByPartition[key.useDataProtection] {
                        return injected
                    }
                    guard current.items.removeValue(forKey: key) != nil else {
                        return SecurityKeychainOperations.statusItemNotFound
                    }
                    return SecurityKeychainOperations.statusSuccess
                }
            }
        )
    }

    private static func bucketKey(from query: CFDictionary) -> BucketKey? {
        guard let dict = query as? [String: Any],
              let service = dict[kSecAttrService as String] as? String,
              let account = dict[kSecAttrAccount as String] as? String
        else {
            return nil
        }
        let useDP = (dict[kSecUseDataProtectionKeychain as String] as? Bool) == true
        return BucketKey(useDataProtection: useDP, service: service, account: account)
    }
}
