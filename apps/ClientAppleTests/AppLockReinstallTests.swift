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

    @Test("A device with no Face ID opens Vetro with its passcode [control:client-applock-passcode]")
    func passcodeOpensVetroWithNoFaceID() async {
        let preferences = InMemoryClientPreferenceBackend()
        preferences.set(true, forKey: FaceIDLockController.preferenceKey)
        let controller = FaceIDLockController(authPort: PasscodeOnlyPort(), preferences: preferences)

        #expect(await controller.unlockSession())
        #expect(!controller.isLocked && controller.isLockEnabled)
        #expect(await !controller.disableLock())
        #expect(controller.isLockEnabled)
    }

    @Test("Only a device with no usable Face ID asks for the passcode", arguments: [
        (canEvaluate: true, isLockedOut: false, policy: LAPolicy.deviceOwnerAuthenticationWithBiometrics),
        (canEvaluate: false, isLockedOut: true, policy: .deviceOwnerAuthenticationWithBiometrics),
        (canEvaluate: false, isLockedOut: false, policy: .deviceOwnerAuthentication)
    ])
    func onlyAMissingFaceIDAsksForThePasscode(canEvaluate: Bool, isLockedOut: Bool, policy: LAPolicy) {
        #expect(LocalAuthenticationBiometricPort.unlockPolicy(
            canEvaluateBiometrics: canEvaluate,
            isLockedOut: isLockedOut
        ) == policy)
    }
}
