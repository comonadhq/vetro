import Foundation
import LocalAuthentication

enum LAContextBiometryType: Equatable, CaseIterable, Sendable {
    case faceID
    case touchID
    case opticID
    case none

    init(_ biometryType: LABiometryType) {
        switch biometryType {
        case .faceID:
            self = .faceID
        case .touchID:
            self = .touchID
        case .opticID:
            self = .opticID
        case .none:
            self = .none
        @unknown default:
            self = .none
        }
    }
}

struct BiometryPresentation: Equatable, Sendable {
    let displayName: LocalizedStringResource
    let systemImage: String
    let toggleTitle: LocalizedStringResource
    let unlockButtonTitle: LocalizedStringResource
    let verifyingButtonTitle: LocalizedStringResource
    let cancelledMessage: LocalizedStringResource
    let unavailableMessage: LocalizedStringResource
    let failedMessage: LocalizedStringResource
}

func biometryPresentation(_ biometryType: LAContextBiometryType) -> BiometryPresentation {
    switch biometryType {
    case .faceID:
        BiometryPresentation(
            displayName: "Face ID",
            systemImage: "faceid",
            toggleTitle: "Face ID Lock",
            unlockButtonTitle: "Unlock with Face ID",
            verifyingButtonTitle: "Verifying Face ID...",
            cancelledMessage: "Face ID was cancelled. Desktop frames remain hidden until unlocked.",
            unavailableMessage: "Face ID is unavailable on this device.",
            failedMessage: "Face ID verification did not succeed."
        )
    case .touchID:
        BiometryPresentation(
            displayName: "Touch ID",
            systemImage: "touchid",
            toggleTitle: "Touch ID Lock",
            unlockButtonTitle: "Unlock with Touch ID",
            verifyingButtonTitle: "Verifying Touch ID...",
            cancelledMessage: "Touch ID was cancelled. Desktop frames remain hidden until unlocked.",
            unavailableMessage: "Touch ID is unavailable on this device.",
            failedMessage: "Touch ID verification did not succeed."
        )
    case .opticID:
        BiometryPresentation(
            displayName: "Optic ID",
            systemImage: "opticid",
            toggleTitle: "Optic ID Lock",
            unlockButtonTitle: "Unlock with Optic ID",
            verifyingButtonTitle: "Verifying Optic ID...",
            cancelledMessage: "Optic ID was cancelled. Desktop frames remain hidden until unlocked.",
            unavailableMessage: "Optic ID is unavailable on this device.",
            failedMessage: "Optic ID verification did not succeed."
        )
    case .none:
        BiometryPresentation(
            displayName: "App Lock",
            systemImage: "lock.fill",
            toggleTitle: "App Lock",
            unlockButtonTitle: "Unlock",
            verifyingButtonTitle: "Verifying...",
            cancelledMessage: "Unlock was cancelled. Desktop frames remain hidden until unlocked.",
            unavailableMessage: "Biometric authentication is unavailable on this device.",
            failedMessage: "Authentication did not succeed."
        )
    }
}
