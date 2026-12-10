import LocalAuthentication
import Testing
@testable import VetroClient

@Suite("Biometry Presentation")
struct BiometryPresentationTests {
    @Test(
        "Biometry types map to their own labels and glyphs [control:biometry-presentation-maps-all-types]"
    )
    func eachBiometryTypeMapsToItsOwnLabelAndGlyph() {
        let face = biometryPresentation(.faceID)
        #expect(face.displayName == "Face ID")
        #expect(face.systemImage == "faceid")
        #expect(face.toggleTitle == "Face ID Lock")
        #expect(face.unlockButtonTitle == "Unlock with Face ID")
        #expect(face.verifyingButtonTitle == "Verifying Face ID...")
        #expect(String(localized: face.cancelledMessage).contains("Face ID"))
        #expect(String(localized: face.unavailableMessage).contains("Face ID"))
        #expect(String(localized: face.failedMessage).contains("Face ID"))

        let touch = biometryPresentation(.touchID)
        #expect(touch.displayName == "Touch ID")
        #expect(touch.systemImage == "touchid")
        #expect(touch.toggleTitle == "Touch ID Lock")
        #expect(touch.unlockButtonTitle == "Unlock with Touch ID")
        #expect(touch.verifyingButtonTitle == "Verifying Touch ID...")
        #expect(String(localized: touch.cancelledMessage).contains("Touch ID"))
        #expect(String(localized: touch.unavailableMessage).contains("Touch ID"))
        #expect(String(localized: touch.failedMessage).contains("Touch ID"))

        let optic = biometryPresentation(.opticID)
        #expect(optic.displayName == "Optic ID")
        #expect(optic.systemImage == "opticid")
        #expect(optic.toggleTitle == "Optic ID Lock")
        #expect(optic.unlockButtonTitle == "Unlock with Optic ID")
        #expect(optic.verifyingButtonTitle == "Verifying Optic ID...")
        #expect(String(localized: optic.cancelledMessage).contains("Optic ID"))
        #expect(String(localized: optic.unavailableMessage).contains("Optic ID"))
        #expect(String(localized: optic.failedMessage).contains("Optic ID"))

        let none = biometryPresentation(.none)
        #expect(none.displayName == "App Lock")
        #expect(none.systemImage == "lock.fill")
        #expect(none.toggleTitle == "App Lock")
        #expect(none.unlockButtonTitle == "Unlock")
        #expect(none.verifyingButtonTitle == "Verifying...")

        for nonFace in [touch, optic, none] {
            let texts = [
                String(localized: nonFace.displayName),
                nonFace.systemImage,
                String(localized: nonFace.toggleTitle),
                String(localized: nonFace.unlockButtonTitle),
                String(localized: nonFace.verifyingButtonTitle),
                String(localized: nonFace.cancelledMessage),
                String(localized: nonFace.unavailableMessage),
                String(localized: nonFace.failedMessage)
            ]
            for text in texts {
                #expect(!text.localizedCaseInsensitiveContains("face"))
            }
        }
    }

    @Test("LABiometryType bridges each system biometry case to LAContextBiometryType")
    func bridgesLocalAuthenticationBiometryTypes() {
        #expect(LAContextBiometryType(.faceID) == .faceID)
        #expect(LAContextBiometryType(.touchID) == .touchID)
        #expect(LAContextBiometryType(.opticID) == .opticID)
        #expect(LAContextBiometryType(.none) == .none)
    }

    @Test("Lock controller reads Touch ID labels and unavailable messages from biometryPresentation")
    @MainActor
    func lockControllerReadsTouchIDPresentation() {
        let port = TouchIDUnavailablePort()
        let controller = FaceIDLockController(
            authPort: port,
            preferences: InMemoryClientPreferenceBackend()
        )

        #expect(controller.lockPresentation.displayName == "Touch ID")
        #expect(controller.lockPresentation.systemImage == "touchid")
        #expect(controller.lockPresentation.toggleTitle == "Touch ID Lock")
        #expect(controller.setLockEnabled(true) == false)
        #expect(controller.lastAuthOutcome == .unavailable("Touch ID is unavailable on this device."))
    }
}

private struct TouchIDUnavailablePort: BiometricAuthPort {
    func biometryType() -> LAContextBiometryType {
        .touchID
    }

    func canEvaluateBiometrics() -> Bool {
        false
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .unavailable("Touch ID is unavailable on this device.")
    }
}
