import Foundation
import LocalAuthentication
import Observation

enum BiometricAuthOutcome: Equatable, Sendable {
    case authenticated
    case cancelled
    case unavailable(String)
    case failed(String)
}

protocol BiometricAuthPort: Sendable {
    func canEvaluateBiometrics() -> Bool
    func authenticate(reason: String) async -> BiometricAuthOutcome
}

struct LocalAuthenticationBiometricPort: BiometricAuthPort {
    func canEvaluateBiometrics() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    func authenticate(reason: String) async -> BiometricAuthOutcome {
        let context = LAContext()
        var availabilityError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &availabilityError) else {
            return .unavailable(availabilityError?.localizedDescription ?? "Face ID is unavailable.")
        }
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: reason
            )
            return success ? .authenticated : .failed("Face ID verification did not succeed.")
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel:
                return .cancelled
            case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet:
                return .unavailable(error.localizedDescription)
            default:
                return .failed(error.localizedDescription)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

protocol ClientPreferenceBackend: Sendable {
    func bool(forKey key: String) -> Bool
    func set(_ value: Bool, forKey key: String)
}

struct UserDefaultsClientPreferenceBackend: ClientPreferenceBackend {
    func bool(forKey key: String) -> Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    func set(_ value: Bool, forKey key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }
}

final class InMemoryClientPreferenceBackend: ClientPreferenceBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var flags: [String: Bool] = [:]

    func bool(forKey key: String) -> Bool {
        lock.withLock { flags[key] ?? false }
    }

    func set(_ value: Bool, forKey key: String) {
        lock.withLock { flags[key] = value }
    }
}

@MainActor
@Observable
final class FaceIDLockController {
    static let preferenceKey = "uk.co.comonad.vetro.client.faceIDLockEnabled"

    private(set) var isLockEnabled: Bool
    private(set) var isPrivacyBlanked = false
    private(set) var isLocked = false
    private(set) var lastAuthOutcome: BiometricAuthOutcome?
    private(set) var blockedFrameCount = 0

    private let authPort: any BiometricAuthPort
    private let preferences: any ClientPreferenceBackend

    init(
        authPort: any BiometricAuthPort = LocalAuthenticationBiometricPort(),
        preferences: any ClientPreferenceBackend = UserDefaultsClientPreferenceBackend()
    ) {
        self.authPort = authPort
        self.preferences = preferences
        isLockEnabled = preferences.bool(forKey: Self.preferenceKey)
    }

    var shouldBlockVideoFrames: Bool {
        isPrivacyBlanked || isLocked
    }

    var canUseBiometrics: Bool {
        authPort.canEvaluateBiometrics()
    }

    func setLockEnabled(_ enabled: Bool) {
        isLockEnabled = enabled
        preferences.set(enabled, forKey: Self.preferenceKey)
        if !enabled {
            isPrivacyBlanked = false
            isLocked = false
            lastAuthOutcome = nil
        }
    }

    func handleSceneWillDeactivateOrBackground() {
        guard isLockEnabled else {
            return
        }
        isPrivacyBlanked = true
        isLocked = true
    }

    func handleSceneDidBecomeActive() {
        if !isLockEnabled {
            isPrivacyBlanked = false
            isLocked = false
        }
    }

    @discardableResult
    func unlockSession() async -> Bool {
        guard isLockEnabled, isLocked else {
            isPrivacyBlanked = false
            isLocked = false
            return true
        }
        let outcome = await authPort.authenticate(reason: "Unlock Vetro session")
        lastAuthOutcome = outcome
        if outcome == .authenticated {
            isLocked = false
            isPrivacyBlanked = false
            return true
        }
        isLocked = true
        isPrivacyBlanked = true
        return false
    }

    func recordBlockedVideoFrame() {
        blockedFrameCount += 1
    }
}
