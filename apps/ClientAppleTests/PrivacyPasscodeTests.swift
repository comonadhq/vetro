import Foundation
import LocalAuthentication
import Testing
@testable import VetroClient

private final class NoSavedFaceContext: LAContext {
    override func canEvaluatePolicy(_ policy: LAPolicy, error: NSErrorPointer) -> Bool {
        guard policy == .deviceOwnerAuthenticationWithBiometrics else {
            return true
        }
        error?.pointee = NSError(domain: LAError.errorDomain, code: LAError.Code.biometryNotEnrolled.rawValue)
        return false
    }

    override func evaluatePolicy(
        _ policy: LAPolicy,
        localizedReason _: String,
        reply: @escaping @Sendable (Bool, (any Error)?) -> Void
    ) {
        reply(policy == .deviceOwnerAuthentication, nil)
    }

    override func evaluateAccessControl(
        _: SecAccessControl,
        operation _: LAAccessControlOperation,
        localizedReason _: String,
        reply: @escaping @Sendable (Bool, (any Error)?) -> Void
    ) {
        reply(true, nil)
    }
}

@MainActor
@Suite("The passcode of the device opens Vetro after a missed check", .timeLimit(.minutes(1)))
struct PrivacyPasscodeTests {
    @Test("The passcode opens Private, and it is no Face ID for the Mac [control:applock-passcode-no-trust]")
    func passcodeOpensPrivate() async throws {
        let port = ScriptedCheckPort([.failed("No match")])
        let store = try await privacyStore(with: privacyLock(port: port))
        #expect(store.privacyChoice.level == .private)
        #expect(await !store.unlockWithFaceID(byItself: true))
        #expect(await store.unlockWithPasscode())
        #expect(!store.faceIDLockController.isLocked && port.passcodePrompts == 1)
        #expect(!store.hasTrustForThisVisit)

        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        #expect(await store.unlockWithFaceID())
        #expect(store.hasTrustForThisVisit)
    }

    @Test("A passcode that arrives while Vetro is away opens it on the return [control:applock-passcode-away]")
    func passcodeWhileAwayOpensOnTheReturn() async throws {
        let port = ScriptedCheckPort()
        let lock = privacyLock(port: port)
        let store = try await privacyStore(with: lock)
        port.setDuringPasscode { @MainActor in
            _ = store.applyScenePhaseChangeSynchronously(.inactive, targetWindows: [])
        }
        #expect(await !store.unlockWithPasscode())
        #expect(lock.isLocked)
        await store.handleScenePhaseChange(.active)
        #expect(!lock.isLocked)
        #expect(!store.hasTrustForThisVisit)
    }

    @Test("A choice that asks each time takes no passcode [control:applock-passcode-strict]")
    func strictTakesNoPasscode() async throws {
        let port = ScriptedCheckPort([.authenticated, .authenticated, .cancelled])
        let store = try await privacyStore(with: privacyLock(port: port))
        #expect(await store.unlockWithFaceID())
        #expect(await store.setPrivacy(PrivacyLevel.strict.choice))
        await store.handleScenePhaseChange(.background)
        await store.handleScenePhaseChange(.active)
        #expect(await !store.unlockWithPasscode())
        #expect(store.faceIDLockController.isLocked && port.passcodePrompts == 0)
    }

    @Test("With no saved face, only the button of Private opens Vetro [control:applock-passcode-no-face]", arguments: [
        (MacActionBiometricPolicy.oncePerSession, true), (.off, false), (.everyAction, false)
    ])
    func noSavedFaceOpensNothingByItself(actions: MacActionBiometricPolicy, opens: Bool) async throws {
        let port = LocalAuthenticationBiometricPort { NoSavedFaceContext() }
        let store = try await privacyStore(with: privacyLock(port: port))
        store.setMacActionBiometricPolicy(actions)
        #expect(await !store.unlockWithFaceID(byItself: true))
        #expect(await !store.unlockWithFaceID())
        #expect(store.faceIDLockController.isLocked)

        #expect(await store.unlockWithPasscode() == opens)
        #expect(store.faceIDLockController.isLocked == !opens)
        #expect(!store.hasTrustForThisVisit)
    }

    @Test(
        "Only App Lock with one check for each visit takes the passcode [control:privacy-passcode-choice]",
        arguments: [(MacActionBiometricPolicy.oncePerSession, true), (.off, false), (.everyAction, false)]
    )
    func onlyOneChoiceTakesThePasscode(actions: MacActionBiometricPolicy, takes: Bool) {
        var choice = PrivacyChoice(cover: .soft, hasAppLock: true, actions: actions, confirmsWindowButtons: false)
        #expect(choice.takesPasscode == takes)
        choice.hasAppLock = false
        #expect(!choice.takesPasscode)
    }
}
