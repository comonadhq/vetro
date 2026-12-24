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
    let unlockButtonTitle: LocalizedStringResource
    let verifyingButtonTitle: LocalizedStringResource
    let approveButtonTitle: LocalizedStringResource
    let cancelledMessage: LocalizedStringResource
    let unavailableMessage: LocalizedStringResource
    let failedMessage: LocalizedStringResource
    let lockoutMessage: LocalizedStringResource

    func problem(isLockedOut: Bool) -> LocalizedStringResource {
        isLockedOut ? lockoutMessage : unavailableMessage
    }
}

func biometryPresentation(_ biometryType: LAContextBiometryType) -> BiometryPresentation {
    switch biometryType {
    case .faceID:
        BiometryPresentation(
            displayName: "Face ID",
            systemImage: "faceid",
            unlockButtonTitle: "Unlock with Face ID",
            verifyingButtonTitle: "Verifying Face ID...",
            approveButtonTitle: "Approve with Face ID",
            cancelledMessage: "You cancelled Face ID. Unlock Vetro to see your Mac.",
            unavailableMessage: "Face ID is not ready on this device. Turn it on in the Settings app.",
            failedMessage: "Face ID did not recognize you. Try again.",
            lockoutMessage: """
            Face ID is locked after too many attempts. Unlock this device with its passcode, then try again.
            """
        )
    case .touchID:
        BiometryPresentation(
            displayName: "Touch ID",
            systemImage: "touchid",
            unlockButtonTitle: "Unlock with Touch ID",
            verifyingButtonTitle: "Verifying Touch ID...",
            approveButtonTitle: "Approve with Touch ID",
            cancelledMessage: "You cancelled Touch ID. Unlock Vetro to see your Mac.",
            unavailableMessage: "Touch ID is not ready on this device. Turn it on in the Settings app.",
            failedMessage: "Touch ID did not recognize you. Try again.",
            lockoutMessage: """
            Touch ID is locked after too many attempts. Unlock this device with its passcode, then try again.
            """
        )
    case .opticID:
        BiometryPresentation(
            displayName: "Optic ID",
            systemImage: "opticid",
            unlockButtonTitle: "Unlock with Optic ID",
            verifyingButtonTitle: "Verifying Optic ID...",
            approveButtonTitle: "Approve with Optic ID",
            cancelledMessage: "You cancelled Optic ID. Unlock Vetro to see your Mac.",
            unavailableMessage: "Optic ID is not ready on this device. Turn it on in the Settings app.",
            failedMessage: "Optic ID did not recognize you. Try again.",
            lockoutMessage: """
            Optic ID is locked after too many attempts. Unlock this device with its passcode, then try again.
            """
        )
    case .none:
        BiometryPresentation(
            displayName: "App Lock",
            systemImage: "lock.fill",
            unlockButtonTitle: "Unlock",
            verifyingButtonTitle: "Verifying...",
            approveButtonTitle: "Approve",
            cancelledMessage: "You cancelled the unlock. Unlock Vetro to see your Mac.",
            unavailableMessage: "This device cannot recognize you yet. Set this up in the Settings app.",
            failedMessage: "The check did not work. Try again.",
            lockoutMessage: """
            The check is locked after too many attempts. Unlock this device with its passcode, then try again.
            """
        )
    }
}
