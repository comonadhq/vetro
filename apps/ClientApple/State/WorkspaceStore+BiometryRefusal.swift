import Foundation

enum PairingBiometrics {
    case same
    case needsTokenVerification
    case changed
    case unavailable
    case neverSaved
}

enum BiometryRepair: CaseIterable {
    case confirmOnMac
    case confirmAfterUnlock
    case pairAgain

    func text(after refused: PairingBiometrics, macName: String) -> LocalizedStringResource? {
        switch (refused, self) {
        case (.same, _), (.needsTokenVerification, _), (.unavailable, _):
            nil
        case (.changed, .confirmOnMac):
            "Face ID or Touch ID on this device changed. Confirm on \(macName) that it was you."
        case (.changed, .confirmAfterUnlock):
            """
            Face ID or Touch ID on this device changed. \
            Unlock \(macName) with its password, then confirm there that it was you.
            """
        case (.changed, .pairAgain):
            "Face ID or Touch ID on this device changed. Pair \(macName) again to use it."
        case (.neverSaved, .confirmOnMac):
            "Face ID or Touch ID on this device is not set up for \(macName) yet. Confirm on the Mac to use it."
        case (.neverSaved, .confirmAfterUnlock):
            """
            Face ID or Touch ID on this device is not set up for \(macName) yet. \
            Unlock the Mac with its password, then confirm there.
            """
        case (.neverSaved, .pairAgain):
            "Face ID or Touch ID on this device is not set up for \(macName) yet. Pair the Mac again to use it."
        }
    }
}

extension WorkspaceStore {
    var biometryRepair: BiometryRepair {
        guard negotiatedProtocolFeatures?.contains(.biometricReconfirm) == true else {
            return .pairAgain
        }
        return isMacLocked ? .confirmAfterUnlock : .confirmOnMac
    }

    var biometryRefusal: LocalizedStringResource? {
        guard case let .refused(state) = biometricDecisionForMacAction else {
            return nil
        }
        return biometryRefusal(for: state)
    }

    func biometryRefusal(for state: PairingBiometrics) -> LocalizedStringResource? {
        switch state {
        case .same, .needsTokenVerification:
            nil
        case .unavailable:
            faceIDLockController.biometryProblem
        case .changed, .neverSaved:
            macUnlockAuthenticator.isBiometryAvailable
                ? biometryRepair.text(after: state, macName: macDisplayName)
                : faceIDLockController.biometryProblem
        }
    }

    var biometryQuestionOnMac: LocalizedStringResource {
        "Click Allow on \(macDisplayName). The question is at the top right of its screen."
    }
}
