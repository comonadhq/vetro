import CryptoNoise
import Foundation
import Synchronization
import UIKit
@testable import VetroClient

extension FaceIDLockController {
    @discardableResult
    func enableLock() -> Bool {
        saveLockEnabled(true)
    }
}

final class ScriptedCheckPort: BiometricAuthPort, Sendable {
    private struct State {
        var outcomes: [BiometricAuthOutcome]
        var prompts = 0
        var passcodePrompts = 0
        var duringPasscode: (@Sendable () async -> Void)?
    }

    private let state: Mutex<State>

    init(_ outcomes: [BiometricAuthOutcome] = []) {
        state = Mutex(State(outcomes: outcomes))
    }

    var prompts: Int { state.withLock { $0.prompts } }
    var passcodePrompts: Int { state.withLock { $0.passcodePrompts } }
    func canEvaluateBiometrics() -> Bool { true }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        state.withLock { current in
            current.prompts += 1
            return current.outcomes.isEmpty ? .authenticated : current.outcomes.removeFirst()
        }
    }

    func setDuringPasscode(_ action: @escaping @Sendable () async -> Void) {
        state.withLock { $0.duringPasscode = action }
    }

    func authenticateWithPasscode(reason _: String) async -> BiometricAuthOutcome {
        let action = state.withLock { current in
            current.passcodePrompts += 1
            return current.duringPasscode
        }
        await action?()
        return .passcode
    }
}

@MainActor
final class InterruptionClock {
    private(set) var now = ContinuousClock.now

    func pass(_ time: Duration) {
        now = now.advanced(by: time)
    }
}

@MainActor
func privacyLock(
    port: any BiometricAuthPort = AvailableBiometricAuthPort(),
    clock: InterruptionClock? = nil,
    isOn: Bool = true
) -> FaceIDLockController {
    let preferences = InMemoryClientPreferenceBackend()
    preferences.set(isOn, forKey: FaceIDLockController.preferenceKey)
    return FaceIDLockController(authPort: port, preferences: preferences, now: { clock?.now ?? .now })
}

@MainActor
func privacyStore(
    with lock: FaceIDLockController,
    sink: (any VideoSampleDisplaySink)? = nil,
    billing: CountingStoreKitClient = CountingStoreKitClient(),
    defaults: UserDefaults? = nil,
    people: MacUnlockBiometricAuthenticator? = nil
) async throws -> WorkspaceStore {
    let keychain = InMemoryClientKeychainBackend()
    let hostStore = PairedHostStore(backend: keychain)
    let identities = ClientIdentityStore(backend: keychain)
    _ = try identities.loadOrCreateStaticKey()
    let hostKey = NoisePrivateKey().publicKey.hexString
    _ = people?.enrollBiometricToken(forHostPublicKeyHex: hostKey)
    try await hostStore.saveHost(PairedHostRecord(
        hostName: "Studio Mac",
        publicKeyHex: hostKey,
        endpoints: ["lan://192.168.1.97:47800"],
        pairedAtUnixSeconds: 1_800_000_000,
        lastConnectedAtUnixSeconds: nil,
        biometricBinding: people.map { .currentSetToken(stateHash: $0.biometricState()) }
    ))
    let store = try WorkspaceStore(
        hostStore: hostStore,
        identityStore: identities,
        groupStore: DeviceGroupStore(backend: keychain),
        entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: billing),
        videoRenderer: sink.map { HardwareVideoRenderer(sink: $0) } ?? HardwareVideoRenderer(),
        faceIDLockController: lock,
        macUnlockAuthenticator: people ?? MacUnlockBiometricAuthenticator(),
        enableBonjour: false,
        tailnetSettings: makeIsolatedTailnetSettings(),
        networkPathMonitor: nil,
        productivityConfig: ClientProductivityConfiguration(toolbarDefaults: defaults)
    )
    store.alerts = ClientAlerts(preferences: InMemoryClientPreferenceBackend())
    await store.loadPairedHosts()
    return store
}

extension WorkspaceStore {
    var hasTrustForThisVisit: Bool {
        sessionBiometricTrust.hasForegroundTrust(for: faceIDLockController.lockGeneration)
    }
}

@MainActor
func withPrivacyWindow(_ body: @MainActor (UIWindow) async throws -> Void) async throws {
    try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844)) { window in
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        try await body(window)
    }
}
