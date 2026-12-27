import Foundation
import LocalAuthentication
import Synchronization
import Testing
@testable import VetroClient

private final class ClosedKeychainBackend: ClientKeychainBackend {
    private let items = InMemoryClientKeychainBackend()
    private let isClosed = Mutex(false)

    func setClosed(_ value: Bool) { isClosed.withLock { $0 = value } }

    func readData(service: String, account: String) throws(ClientKeychainError) -> Data? {
        try mustBeOpen()
        return try items.readData(service: service, account: account)
    }

    func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError) {
        try mustBeOpen()
        try items.writeData(data, service: service, account: account)
    }

    func deleteData(service: String, account: String) throws(ClientKeychainError) {
        try mustBeOpen()
        try items.deleteData(service: service, account: account)
    }

    private func mustBeOpen() throws(ClientKeychainError) {
        if isClosed.withLock({ $0 }) { throw .readFailed("The device is locked") }
    }
}

private struct PasscodeOnlyPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool { false }
    func authenticate(reason _: String) async -> BiometricAuthOutcome { .unavailable("No Face ID") }
    func authenticateToUnlock(reason _: String) async -> BiometricAuthOutcome { .authenticated }
}

@MainActor
@Suite("App Lock After a New Install")
struct AppLockReinstallTests {
    @Test("App Lock stays on after a person deletes Vetro and installs it again [control:client-applock-reinstall]")
    func appLockStaysOnAfterANewInstall() async {
        let keychain = InMemoryClientKeychainBackend()
        let port = AvailableBiometricAuthPort()
        let firstInstall = FaceIDLockController(
            authPort: port,
            preferences: AppLockPreferenceBackend(keychain: keychain, preferences: InMemoryClientPreferenceBackend())
        )
        #expect(firstInstall.enableLock())

        let preferencesOfTheNewInstall = InMemoryClientPreferenceBackend()
        let backend = AppLockPreferenceBackend(keychain: keychain, preferences: preferencesOfTheNewInstall)
        let secondInstall = FaceIDLockController(authPort: port, preferences: backend)
        #expect(secondInstall.isLockEnabled && secondInstall.isLocked && secondInstall.isPrivacyBlanked)

        #expect(await secondInstall.unlockSession())
        #expect(await secondInstall.disableLock())
        #expect(!FaceIDLockController(authPort: port, preferences: backend).isLockEnabled)
    }

    @Test("App Lock from an earlier version gets its place in the Keychain [control:client-applock-earlier-version]")
    func appLockOfAnEarlierVersionStaysOn() {
        let keychain = InMemoryClientKeychainBackend()
        let earlier = InMemoryClientPreferenceBackend()
        earlier.set(true, forKey: FaceIDLockController.preferenceKey)
        let updated = AppLockPreferenceBackend(keychain: keychain, preferences: earlier)
        #expect(FaceIDLockController(authPort: AvailableBiometricAuthPort(), preferences: updated).isLocked)

        let newInstall = AppLockPreferenceBackend(keychain: keychain, preferences: InMemoryClientPreferenceBackend())
        #expect(FaceIDLockController(authPort: AvailableBiometricAuthPort(), preferences: newInstall).isLocked)
    }

    @Test(
        "App Lock changes only when the Keychain saves the choice [control:client-applock-save]",
        arguments: [true, false]
    )
    func failedChangeKeepsTheLastSavedChoice(wasEnabled: Bool) async {
        let keychain = ClosedKeychainBackend()
        let local = InMemoryClientPreferenceBackend()
        let backend = AppLockPreferenceBackend(keychain: keychain, preferences: local)
        let port = AvailableBiometricAuthPort()
        let controller = FaceIDLockController(authPort: port, preferences: backend)
        if wasEnabled {
            #expect(controller.enableLock())
        }

        keychain.setClosed(true)
        let changed = wasEnabled ? await controller.disableLock() : controller.enableLock()
        #expect(!changed)
        #expect(controller.isLockEnabled == wasEnabled)
        #expect(local.bool(forKey: FaceIDLockController.preferenceKey) == wasEnabled)
        guard case .failed = controller.lastAuthOutcome else {
            Issue.record("The person must know that the setting did not change.")
            return
        }

        keychain.setClosed(false)
        let restored = AppLockPreferenceBackend(keychain: keychain, preferences: InMemoryClientPreferenceBackend())
        #expect(FaceIDLockController(authPort: port, preferences: restored).isLocked == wasEnabled)
        let retried = wasEnabled ? await controller.disableLock() : controller.enableLock()
        #expect(retried)
        #expect(FaceIDLockController(authPort: port, preferences: restored).isLocked != wasEnabled)
    }

    @Test(
        "A start with a closed Keychain is locked, until the app can read it [control:client-applock-no-keychain]",
        arguments: [true, false]
    )
    func startWithNoKeychainIsLocked(isAppLockOn: Bool) {
        let keychain = ClosedKeychainBackend()
        let backend = AppLockPreferenceBackend(keychain: keychain, preferences: InMemoryClientPreferenceBackend())
        backend.set(isAppLockOn, forKey: FaceIDLockController.preferenceKey)
        keychain.setClosed(true)
        let controller = FaceIDLockController(
            authPort: AvailableBiometricAuthPort(),
            preferences: backend,
            initialSceneState: .inactive
        )
        #expect(controller.isLocked && controller.isPrivacyBlanked)

        keychain.setClosed(false)
        controller.handleSceneDidBecomeActive()
        #expect(controller.isLockEnabled == isAppLockOn)
        #expect(controller.isLocked == isAppLockOn && controller.isPrivacyBlanked == isAppLockOn)
    }

    @Test("A device with no saved face opens Vetro with its passcode [control:client-applock-passcode]")
    func passcodeOpensVetroWithNoSavedFace() async {
        let preferences = InMemoryClientPreferenceBackend()
        preferences.set(true, forKey: FaceIDLockController.preferenceKey)
        let controller = FaceIDLockController(authPort: PasscodeOnlyPort(), preferences: preferences)

        #expect(await controller.unlockSession())
        #expect(!controller.isLocked && controller.isLockEnabled)
        #expect(await !controller.disableLock())
        #expect(controller.isLockEnabled)
    }

    @Test("Only a device with no saved face or finger asks for the passcode", arguments: [
        (problem: nil, policy: LAPolicy.deviceOwnerAuthenticationWithBiometrics),
        (problem: LAError.Code.biometryNotAvailable, policy: .deviceOwnerAuthenticationWithBiometrics),
        (problem: .biometryLockout, policy: .deviceOwnerAuthenticationWithBiometrics),
        (problem: .biometryNotEnrolled, policy: .deviceOwnerAuthentication)
    ])
    func onlyNoSavedFaceAsksForThePasscode(problem: LAError.Code?, policy: LAPolicy) {
        #expect(LocalAuthenticationBiometricPort.unlockPolicy(after: problem) == policy)
    }
}
