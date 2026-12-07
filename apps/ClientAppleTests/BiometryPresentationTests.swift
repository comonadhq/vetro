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
        #expect(face.cancelledMessage.contains("Face ID"))
        #expect(face.unavailableMessage.contains("Face ID"))
        #expect(face.failedMessage.contains("Face ID"))

        let touch = biometryPresentation(.touchID)
        #expect(touch.displayName == "Touch ID")
        #expect(touch.systemImage == "touchid")
        #expect(touch.toggleTitle == "Touch ID Lock")
        #expect(touch.unlockButtonTitle == "Unlock with Touch ID")
        #expect(touch.verifyingButtonTitle == "Verifying Touch ID...")
        #expect(touch.cancelledMessage.contains("Touch ID"))
        #expect(touch.unavailableMessage.contains("Touch ID"))
        #expect(touch.failedMessage.contains("Touch ID"))

        let optic = biometryPresentation(.opticID)
        #expect(optic.displayName == "Optic ID")
        #expect(optic.systemImage == "opticid")
        #expect(optic.toggleTitle == "Optic ID Lock")
        #expect(optic.unlockButtonTitle == "Unlock with Optic ID")
        #expect(optic.verifyingButtonTitle == "Verifying Optic ID...")
        #expect(optic.cancelledMessage.contains("Optic ID"))
        #expect(optic.unavailableMessage.contains("Optic ID"))
        #expect(optic.failedMessage.contains("Optic ID"))

        let none = biometryPresentation(.none)
        #expect(none.displayName == "App Lock")
        #expect(none.systemImage == "lock.fill")
        #expect(none.toggleTitle == "App Lock")
        #expect(none.unlockButtonTitle == "Unlock")
        #expect(none.verifyingButtonTitle == "Verifying...")

        for nonFace in [touch, optic, none] {
            let texts = [
                nonFace.displayName,
                nonFace.systemImage,
                nonFace.toggleTitle,
                nonFace.unlockButtonTitle,
                nonFace.verifyingButtonTitle,
                nonFace.cancelledMessage,
                nonFace.unavailableMessage,
                nonFace.failedMessage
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
