import LocalAuthentication
import Testing
@testable import VetroClient

@Suite("Biometry Presentation")
struct BiometryPresentationTests {
    private struct Sensor {
        let type: LAContextBiometryType
        let name: String
        let systemImage: String
    }

    @Test(
        "Biometry types map to their own labels and glyphs [control:biometry-presentation-maps-all-types]"
    )
    func eachBiometryTypeMapsToItsOwnLabelAndGlyph() {
        let sensors = [
            Sensor(type: .faceID, name: "Face ID", systemImage: "faceid"),
            Sensor(type: .touchID, name: "Touch ID", systemImage: "touchid"),
            Sensor(type: .opticID, name: "Optic ID", systemImage: "opticid")
        ]
        for sensor in sensors {
            let presentation = biometryPresentation(sensor.type)
            #expect(presentation.systemImage == sensor.systemImage)
            #expect(String(localized: presentation.displayName) == sensor.name)
            for text in localizedTexts(of: presentation) {
                #expect(text.contains(sensor.name))
                for other in sensors where other.name != sensor.name {
                    #expect(!text.contains(other.name))
                }
            }
        }

        let none = biometryPresentation(.none)
        #expect(none.systemImage == "lock.fill")
        #expect(none.displayName == "App Lock")
        for text in localizedTexts(of: none) {
            for sensor in sensors {
                #expect(!text.contains(sensor.name))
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
    func lockControllerReadsTouchIDPresentation() async {
        let port = TouchIDUnavailablePort()
        let controller = FaceIDLockController(
            authPort: port,
            preferences: InMemoryClientPreferenceBackend()
        )

        #expect(controller.lockPresentation.displayName == "Touch ID")
        #expect(controller.lockPresentation.systemImage == "touchid")
        #expect(await controller.confirmPerson(reason: "Change the Privacy setting") == false)
        #expect(controller
            .lastAuthOutcome == .unavailable("Touch ID is not ready on this device. Turn it on in the Settings app."))
    }

    @Test("After too many attempts, App Lock asks for the passcode of the device [control:biometry-lockout]")
    @MainActor
    func lockoutAsksForThePasscode() async {
        let controller = FaceIDLockController(
            authPort: LockedOutPort(),
            preferences: InMemoryClientPreferenceBackend()
        )
        #expect(await controller.confirmPerson(reason: "Change the Privacy setting") == false)
        #expect(controller.lastAuthOutcome == .lockedOut)
        #expect(String(localized: controller.lockPresentation.lockoutMessage)
            == "Face ID is locked after too many attempts. Unlock this device with its passcode, then try again.")
    }

    private func localizedTexts(of presentation: BiometryPresentation) -> [String] {
        [
            presentation.displayName,
            presentation.unlockButtonTitle,
            presentation.verifyingButtonTitle,
            presentation.unavailableMessage,
            presentation.failedMessage,
            presentation.lockoutMessage
        ].map { String(localized: $0) }
    }
}

private struct LockedOutPort: BiometricAuthPort {
    func biometryType() -> LAContextBiometryType {
        .faceID
    }

    func canEvaluateBiometrics() -> Bool {
        false
    }

    func isLockedOut() -> Bool {
        true
    }

    func authenticate(reason _: String) async -> BiometricAuthOutcome {
        .cancelled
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
        .unavailable("Touch ID is not ready on this device. Turn it on in the Settings app.")
    }
}
