import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

let pairedBiometrics = Data("faces of the owner".utf8)

extension ClientBiometricUnlockTests {
    static let lockedHostState = HostLockStatePayload(
        isScreenLocked: true, isRemoteUnlockEnabled: true, isRemoteUnlockConfigured: true
    )
    static let unlockedHostState = HostLockStatePayload(
        isScreenLocked: false, isRemoteUnlockEnabled: true, isRemoteUnlockConfigured: true
    )

    func makeChallenge(requestID: UUID, nonceByte: UInt8) throws -> UnlockChallengePayload {
        try UnlockChallengePayload(
            requestID: requestID,
            challengeID: UUID(),
            nonce: Data(repeating: nonceByte, count: 32),
            expiresAtUnixSeconds: 1_900_000_030
        )
    }

    func makeConnectedStore(
        lockController: FaceIDLockController? = nil,
        authenticator: MacUnlockBiometricAuthenticator,
        biometricState: Data? = pairedBiometrics,
        billingClient: CountingStoreKitClient? = nil
    ) async throws -> (WorkspaceStore, ScriptedHostUpdateTransport) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let identityStore = ClientIdentityStore(backend: keychain)
        _ = try identityStore.loadOrCreateStaticKey()
        let hostKey = NoisePrivateKey().publicKey
        let record = try await hostStore.saveHost(
            PairedHostRecord(
                hostName: "Studio Mac",
                publicKeyHex: hostKey.hexString,
                endpoints: ["lan://192.168.1.20:51234"],
                pairedAtUnixSeconds: 1000,
                lastConnectedAtUnixSeconds: 1000,
                biometricState: biometricState
            )
        )
        if billingClient != nil {
            try await hostStore.saveHost(PairedHostRecord(
                hostName: "First Mac",
                publicKeyHex: NoisePrivateKey().publicKey.hexString,
                endpoints: ["lan://192.168.1.21:51234"],
                pairedAtUnixSeconds: 500,
                lastConnectedAtUnixSeconds: nil
            ))
        }
        let transport = ScriptedHostUpdateTransport()
        let resolvedLock = lockController ?? FaceIDLockController(
            authPort: CountingPrivacyAuthPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: identityStore,
            groupStore: DeviceGroupStore(backend: keychain),
            cloudflareAuthStore: CloudflareAuthStore(backend: keychain),
            entitlementAdapter: billingClient.map {
                StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: $0)
            } ?? StoreKitEntitlementAdapter(),
            faceIDLockController: resolvedLock,
            macUnlockAuthenticator: authenticator,
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil,
            widgetSnapshotStore: WidgetSnapshotStore(backend: InMemoryWidgetSnapshotBackend())
        )
        await store.refreshEntitlement()
        await store.loadPairedHosts()
        try await store.connect(to: record)
        try await waitForCondition { store.connectionState.isConnected }
        return (store, transport)
    }

    func waitForCondition(
        attempts: Int = 100,
        condition: @MainActor () async -> Bool
    ) async throws {
        for _ in 0 ..< attempts {
            if await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Timed out waiting for ClientBiometricUnlockTests condition")
    }
}

final class CountingPrivacyAuthPort: BiometricAuthPort {
    private let calls = Mutex<Int>(0)

    func callCount() -> Int {
        calls.withLock { $0 }
    }

    func canEvaluateBiometrics() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        calls.withLock { $0 += 1 }
        return .authenticated
    }
}

actor BiometricContinuationGate {
    private var continuation: CheckedContinuation<BiometricUnlockClientOutcome, Never>?
    private var pendingOutcome: BiometricUnlockClientOutcome?

    func wait() async -> BiometricUnlockClientOutcome {
        if let pendingOutcome {
            self.pendingOutcome = nil
            return pendingOutcome
        }
        return await withCheckedContinuation { cont in
            continuation = cont
        }
    }

    func resume(with outcome: BiometricUnlockClientOutcome) {
        if let continuation {
            self.continuation = nil
            continuation.resume(returning: outcome)
        } else {
            pendingOutcome = outcome
        }
    }
}
