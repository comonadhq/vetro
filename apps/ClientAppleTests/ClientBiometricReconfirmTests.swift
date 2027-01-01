import CoreProtocol
import CryptoNoise
import Foundation
import LocalAuthentication
import Security
import Synchronization
import Testing
@testable import VetroClient

@Suite("Client Biometric Current-Set Token, Migration, and 1-Tap Re-confirm", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct ClientBiometricReconfirmTests {
    @Test("New pairing stores currentSetToken and survives OS stateHash shifts [control:biometric-current-set]")
    func newPairingSurvivesStateHashShifts() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let hash = Mutex(Data("ios-27.1-hash".utf8))
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            readBiometricState: { hash.withLock(\.self) },
            tokenStore: tokenStore
        )
        let hostStore = PairedHostStore(backend: keychain)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: CountingPrivacyAuthPort(),
                preferences: InMemoryClientPreferenceBackend()
            ),
            macUnlockAuthenticator: authenticator,
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in ScriptedHostUpdateTransport() },
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        await store.refreshEntitlement()

        let hostKey = NoisePrivateKey().publicKey
        let uri = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: ["lan://192.168.1.20:54321"],
            hostName: "Studio Mac"
        ).encodeURI()

        let paired = try await store.pairWithQRURI(uri)
        #expect(paired.biometricBinding == .currentSetToken(stateHash: Data("ios-27.1-hash".utf8)))
        #expect(paired.biometricState == nil)
        #expect(tokenStore.hasValidToken(forHostPublicKeyHex: hostKey.hexString))

        try await store.connect(to: paired)
        try await waitForCondition { store.connectionState.isConnected }
        #expect(store.pairingBiometrics == .same)

        hash.withLock { $0 = Data("ios-27.2-beta-shifted-hash".utf8) }
        #expect(store.pairingBiometrics == .needsTokenVerification)
        #expect(store.biometricDecisionForMacAction == .requireFreshPrompt)
        await store.refreshVerifiedBiometricStateHashIfNeeded(forHostPublicKeyHex: hostKey.hexString)
        #expect(store.pairingBiometrics == .same)

        tokenStore.simulateBiometricChange()
        #expect(store.pairingBiometrics == .changed)
        #expect(store.canOfferBiometricReconfirm)

        await store.disconnect(reason: "test complete")
        await store.removeHost(paired)
        #expect(tokenStore.deleteCount >= 1)
    }

    @Test("Legacy stateHash migrates one-way to currentSetToken and never silently re-migrates after invalidation")
    func legacyStateHashMigratesOneWay() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let identityStore = ClientIdentityStore(backend: keychain)
        _ = try identityStore.loadOrCreateStaticKey()
        let legacyHash = Data("legacy-hash-v1".utf8)
        let currentHash = Mutex(legacyHash)
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let hostKey = NoisePrivateKey().publicKey
        let legacyRecord = try await hostStore.saveHost(
            PairedHostRecord(
                hostName: "Legacy Mac",
                publicKeyHex: hostKey.hexString,
                endpoints: ["lan://192.168.1.22:51234"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: 1000,
                biometricState: legacyHash
            )
        )
        #expect(legacyRecord.biometricBinding == .legacyStateHash(legacyHash))

        let transport = ScriptedHostUpdateTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: identityStore,
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: CountingPrivacyAuthPort(),
                preferences: InMemoryClientPreferenceBackend()
            ),
            macUnlockAuthenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                readBiometricState: { currentHash.withLock(\.self) },
                tokenStore: tokenStore
            ),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        await store.refreshEntitlement()
        await store.loadPairedHosts()
        try await store.connect(to: legacyRecord)
        try await waitForCondition {
            store.pairedHosts.first?.biometricBinding == .currentSetToken(stateHash: legacyHash)
        }

        let persisted = try await hostStore.loadHosts().first
        #expect(persisted?.biometricBinding == .currentSetToken(stateHash: legacyHash))
        #expect(persisted?.biometricState == nil)
        #expect(tokenStore.hasValidToken(forHostPublicKeyHex: hostKey.hexString))

        currentHash.withLock { $0 = Data("shifted-after-os-update".utf8) }
        #expect(store.pairingBiometrics == .needsTokenVerification)
        await store.refreshVerifiedBiometricStateHashIfNeeded(forHostPublicKeyHex: hostKey.hexString)
        #expect(store.pairingBiometrics == .same)

        tokenStore.simulateBiometricChange()
        #expect(store.pairingBiometrics == .changed)
        await store.migrateLegacyBiometricBindingIfNeeded()
        #expect(store.pairingBiometrics == .changed)
        #expect(!tokenStore.hasValidToken(forHostPublicKeyHex: hostKey.hexString))

        await store.disconnect(reason: "test complete")
    }

    @Test("1-tap Confirm on Mac enrolls a fresh token on approval without re-pairing [control:biometric-reconfirm]")
    func oneTapConfirmOnMacRestoresBiometrics() async throws {
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let hostKey = NoisePrivateKey().publicKey
        let (store, transport) = try await makeConnectedReconfirmStore(
            hostKey: hostKey,
            binding: .currentSetToken(stateHash: nil),
            tokenStore: tokenStore,
            readBiometricState: { Data("active".utf8) }
        )

        #expect(store.pairingBiometrics == .changed)
        #expect(store.canOfferBiometricReconfirm)

        let deniedID = try #require(await store.requestBiometricReconfirm())
        #expect(store.biometricReconfirmState.isWaitingForMac)
        try await transport.enqueueControl(.biometricReconfirm(.result(requestID: deniedID, status: .denied)))
        try await waitForCondition { !store.biometricReconfirmState.isWaitingForMac }
        #expect(store.biometricReconfirmState.isFailureNotice)
        #expect(store.pairingBiometrics == .changed)

        let approvedID = try #require(await store.requestBiometricReconfirm())
        try await waitForCondition {
            await transport.sentControlMessages.contains(.biometricReconfirm(.request(requestID: approvedID)))
        }
        try await transport.enqueueControl(.biometricReconfirm(.result(requestID: approvedID, status: .approved)))
        try await waitForCondition {
            !store.biometricReconfirmState.isWaitingForMac && store.pairingBiometrics == .same
        }
        #expect(!store.biometricReconfirmState.isFailureNotice)
        #expect(tokenStore.hasValidToken(forHostPublicKeyHex: hostKey.hexString))
        #expect(!store.canOfferBiometricReconfirm)

        await store.disconnect(reason: "test complete")
    }

    @Test(
        "Confirm on Mac comes when the lock is over, in each order of its messages [control:biometric-reconfirm-order]",
        arguments: [[false], [true, false], [false, true]]
    )
    func repairWaitsForTheEndOfTheLock(blockEnds: [Bool]) async throws {
        let (store, transport) = try await makeConnectedReconfirmStore(
            hostKey: NoisePrivateKey().publicKey,
            binding: .currentSetToken(stateHash: nil),
            tokenStore: InMemoryPairingBiometricTokenStore(),
            readBiometricState: { Data("active".utf8) }
        )
        func lock(_ isLocked: Bool) -> ControlMessage {
            .hostLockState(HostLockStatePayload(
                isScreenLocked: isLocked,
                isRemoteUnlockEnabled: true,
                isRemoteUnlockConfigured: true
            ))
        }
        func repair(_ way: BiometryRepair) -> LocalizedStringResource? {
            way.text(after: .changed, macName: store.macDisplayName)
        }
        try await transport.enqueueControl(lock(true))
        if blockEnds.contains(true) { try await transport.enqueueControl(.inputBlock(.screenLocked)) }
        try await waitForCondition {
            store.isMacLocked && (store.screenState.reportedBlock != nil) == blockEnds.contains(true)
        }
        #expect(await store.requestBiometricMacUnlock() == nil)

        for isEndOfBlock in blockEnds {
            #expect(store.macUnlockState.noticeMessage == repair(.confirmAfterUnlock))
            #expect(store.isMacLocked && !store.canOfferBiometricReconfirm)
            try await transport.enqueueControl(isEndOfBlock ? .inputBlock(nil) : lock(false))
            try await waitForCondition {
                isEndOfBlock
                    ? store.screenState.reportedBlock == nil
                    : store.macUnlockState.hostLockState?.isScreenLocked == false
            }
        }
        #expect(store.macUnlockState.noticeMessage == repair(.confirmOnMac))
        #expect(store.macUnlockState.isFailureNotice && store.canOfferBiometricReconfirm)
        #expect(store.faceIDLockController.saveLockEnabled(true))
        await store.handleScenePhaseChange(.background)
        #expect(!store.canOfferBiometricReconfirm && store.needsBiometricReconfirm)
        #expect(store.faceIDLockController.saveLockEnabled(false))
        await store.handleScenePhaseChange(.active)

        let requestID = try #require(await store.requestBiometricReconfirm())
        #expect(store.macUnlockState.noticeMessage == nil)
        try await waitForCondition {
            await transport.sentControlMessages.contains(.biometricReconfirm(.request(requestID: requestID)))
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("Backgrounding sends session-bound biometric reconfirm cancellation to Mac")
    func backgroundingCancelsPendingReconfirmOnMac() async throws {
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let hostKey = NoisePrivateKey().publicKey
        let (store, transport) = try await makeConnectedReconfirmStore(
            hostKey: hostKey,
            binding: .currentSetToken(stateHash: nil),
            tokenStore: tokenStore,
            readBiometricState: { Data("active".utf8) }
        )

        let requestID = try #require(await store.requestBiometricReconfirm())
        #expect(store.biometricReconfirmState.isWaitingForMac)

        await store.handleScenePhaseChange(.background)
        #expect(!store.biometricReconfirmState.isWaitingForMac)
        try await waitForCondition {
            await transport.sentControlMessages.contains(.biometricReconfirm(.cancel(requestID: requestID)))
        }
        await store.disconnect(reason: "test complete")
    }

    func makeConnectedReconfirmStore(
        hostKey: NoisePublicKey,
        binding: PairingBiometricBinding,
        tokenStore: any PairingBiometricTokenStoring,
        readBiometricState: @escaping MacUnlockBiometricAuthenticator.BiometricStateReader
    ) async throws -> (WorkspaceStore, ScriptedHostUpdateTransport) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let identityStore = ClientIdentityStore(backend: keychain)
        _ = try identityStore.loadOrCreateStaticKey()
        let record = try await hostStore.saveHost(
            PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.hexString,
                endpoints: ["lan://192.168.1.25:51234"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: 1000,
                biometricBinding: binding
            )
        )
        let transport = ScriptedHostUpdateTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: identityStore,
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: CountingPrivacyAuthPort(),
                preferences: InMemoryClientPreferenceBackend()
            ),
            macUnlockAuthenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                readBiometricState: readBiometricState,
                tokenStore: tokenStore
            ),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        await store.refreshEntitlement()
        store.privacy.cover = .strong
        await store.loadPairedHosts()
        try await store.connect(to: record)
        try await waitForCondition { store.connectionState.isConnected }
        return (store, transport)
    }

    private func waitForCondition(
        timeout: Duration = .seconds(5),
        condition: @MainActor () async -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("Timed out waiting for ClientBiometricReconfirmTests condition")
    }
}

extension ClientBiometricReconfirmTests {
    @Test("Re-pairing when biometric enrollment fails deletes any prior Keychain token")
    func rePairingWhenBiometricEnrollmentFailsDeletesStaleToken() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let tokenStore = InMemoryPairingBiometricTokenStore()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            faceIDLockController: FaceIDLockController(
                authPort: CountingPrivacyAuthPort(),
                preferences: InMemoryClientPreferenceBackend()
            ),
            macUnlockAuthenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                readBiometricState: { Data("face-v1".utf8) },
                tokenStore: tokenStore
            ),
            enableBonjour: false,
            clock: { 1500 },
            transportFactory: { _ in ScriptedHostUpdateTransport() },
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        await store.refreshEntitlement()

        let hostKey = NoisePrivateKey().publicKey
        let uri = try PairingPayload(
            hostPublicKey: hostKey,
            preSharedKey: NoisePreSharedKey.generate(),
            expiresAtUnixSeconds: 2000,
            endpoints: ["lan://192.168.1.20:54321"],
            hostName: "Studio Mac"
        ).encodeURI()

        _ = try await store.pairWithQRURI(uri)
        #expect(tokenStore.hasValidToken(forHostPublicKeyHex: hostKey.hexString))

        tokenStore.setEnrollShouldFail(true)
        let repaired = try await store.pairWithQRURI(uri)
        #expect(repaired.biometricBinding == .none)
        #expect(!tokenStore.hasValidToken(forHostPublicKeyHex: hostKey.hexString))
    }

    @Test("SystemPairingBiometricTokenStore.hasValidToken forbids interactive Face ID prompts to prevent render loops")
    func systemTokenPresenceForbidsInteractiveFaceIDPrompt() async throws {
        struct ProbeState {
            var interactivePrompts = 0
            var inspectedQueries = 0
            var simulatedStatus: OSStatus = errSecInteractionNotAllowed
        }
        let probe = Mutex(ProbeState())
        let systemStore = SystemPairingBiometricTokenStore(
            service: "uk.co.comonad.vetro.test.probe",
            copyMatching: { query, _ in
                let dict = query as NSDictionary
                let context = dict[kSecUseAuthenticationContext as String] as? LAContext
                let asksAttributes = (dict[kSecReturnAttributes as String] as? Bool) == true
                let asksData = (dict[kSecReturnData as String] as? Bool) == true
                return probe.withLock { state in
                    state.inspectedQueries += 1
                    if context?.interactionNotAllowed != true {
                        state.interactivePrompts += 1
                    }
                    guard asksAttributes, !asksData else { return errSecParam }
                    return state.simulatedStatus
                }
            }
        )

        let hostKey = NoisePrivateKey().publicKey
        let savedHash = Data("paired-face".utf8)
        let (store, _) = try await makeConnectedReconfirmStore(
            hostKey: hostKey,
            binding: .currentSetToken(stateHash: savedHash),
            tokenStore: systemStore,
            readBiometricState: { savedHash }
        )
        defer { Task { await store.disconnect(reason: "test complete") } }

        for _ in 0 ..< 3 {
            #expect(store.pairingBiometrics == .same)
            _ = store.needsBiometricCheckForMacAction
            _ = store.canOfferBiometricReconfirm
        }
        let afterActive = probe.withLock(\.self)
        #expect(afterActive.inspectedQueries == 9 && afterActive.interactivePrompts == 0)

        for (status, expected) in [
            (errSecSuccess, true),
            (errSecInteractionNotAllowed, true),
            (errSecItemNotFound, false),
            (errSecAuthFailed, false)
        ] {
            probe.withLock { $0.simulatedStatus = status }
            #expect(systemStore.hasValidToken(forHostPublicKeyHex: hostKey.hexString) == expected)
        }
        #expect(probe.withLock(\.interactivePrompts) == 0)
    }
}

final class InMemoryPairingBiometricTokenStore: PairingBiometricTokenStoring {
    private struct State {
        var enrolledHosts: Set<String> = []
        var invalidatedSecretHosts: Set<String> = []
        var enrollShouldFail = false
        var deleteCount = 0
        var verifyCount = 0
    }

    private let state = Mutex(State())

    var deleteCount: Int {
        state.withLock(\.deleteCount)
    }

    var verifyCount: Int {
        state.withLock(\.verifyCount)
    }

    func setEnrollShouldFail(_ shouldFail: Bool) {
        state.withLock { $0.enrollShouldFail = shouldFail }
    }

    func simulateBiometricChange() {
        state.withLock {
            $0.enrolledHosts.removeAll()
            $0.invalidatedSecretHosts.removeAll()
        }
    }

    func simulateBiometricSetChangedKeepingAttributeRow() {
        state.withLock {
            $0.invalidatedSecretHosts.formUnion($0.enrolledHosts)
        }
    }

    func enrollToken(forHostPublicKeyHex hostPublicKeyHex: String) -> Bool {
        state.withLock {
            guard !$0.enrollShouldFail else { return false }
            $0.invalidatedSecretHosts.remove(hostPublicKeyHex)
            _ = $0.enrolledHosts.insert(hostPublicKeyHex)
            return true
        }
    }

    func hasValidToken(forHostPublicKeyHex hostPublicKeyHex: String) -> Bool {
        state.withLock { $0.enrolledHosts.contains(hostPublicKeyHex) }
    }

    func deleteToken(forHostPublicKeyHex hostPublicKeyHex: String) {
        state.withLock {
            $0.enrolledHosts.remove(hostPublicKeyHex)
            $0.invalidatedSecretHosts.remove(hostPublicKeyHex)
            $0.deleteCount += 1
        }
    }

    func verifyFreshToken(
        forHostPublicKeyHex hostPublicKeyHex: String,
        reason _: String
    ) async -> PairingBiometricCheckOutcome {
        state.withLock {
            $0.verifyCount += 1
            let isValid = $0.enrolledHosts.contains(hostPublicKeyHex)
                && !$0.invalidatedSecretHosts.contains(hostPublicKeyHex)
            return isValid ? .authenticated : .biometricsChanged
        }
    }
}
