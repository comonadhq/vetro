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
    func biometryType() -> LAContextBiometryType
    func canEvaluateBiometrics() -> Bool
    func authenticate(reason: String) async -> BiometricAuthOutcome
}

extension BiometricAuthPort {
    func biometryType() -> LAContextBiometryType {
        canEvaluateBiometrics() ? .faceID : .none
    }
}

struct LocalAuthenticationBiometricPort: BiometricAuthPort {
    func biometryType() -> LAContextBiometryType {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return LAContextBiometryType(context.biometryType)
    }

    func canEvaluateBiometrics() -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    func authenticate(reason: String) async -> BiometricAuthOutcome {
        let context = LAContext()
        var availabilityError: NSError?
        let canEvaluate = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &availabilityError)
        let presentation = biometryPresentation(LAContextBiometryType(context.biometryType))
        guard canEvaluate else {
            return .unavailable(
                availabilityError?.localizedDescription ?? String(localized: presentation.unavailableMessage)
            )
        }
        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
                localizedReason: reason
            )
            return success ? .authenticated : .failed(String(localized: presentation.failedMessage))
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

enum PrivacySceneState: Equatable, Sendable {
    case active
    case inactive
    case background
}

@MainActor
@Observable
final class FaceIDLockController {
    static let preferenceKey = "uk.co.comonad.vetro.client.faceIDLockEnabled"

    private(set) var isLockEnabled: Bool
    private(set) var isPrivacyBlanked = false
    private(set) var isLocked = false
    private(set) var sceneState: PrivacySceneState = .active
    private(set) var isAuthenticating = false
    private(set) var lastAuthOutcome: BiometricAuthOutcome?
    private(set) var blockedFrameCount = 0

    private let authPort: any BiometricAuthPort
    private let preferences: any ClientPreferenceBackend
    private var lockGeneration: UInt64 = 0
    private var pendingAuthenticatedGeneration: UInt64?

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

    var lockPresentation: BiometryPresentation {
        biometryPresentation(authPort.biometryType())
    }

    @discardableResult
    func setLockEnabled(_ enabled: Bool) -> Bool {
        guard !isLocked, sceneState == .active else {
            return false
        }
        if enabled, !authPort.canEvaluateBiometrics() {
            lastAuthOutcome = .unavailable(String(localized: lockPresentation.unavailableMessage))
            return false
        }
        isLockEnabled = enabled
        preferences.set(enabled, forKey: Self.preferenceKey)
        if !enabled {
            isPrivacyBlanked = false
            isLocked = false
            pendingAuthenticatedGeneration = nil
            lastAuthOutcome = nil
        }
        return true
    }

    func handleSceneWillDeactivateOrBackground(isBackground: Bool = false) {
        let previousState = sceneState
        sceneState = isBackground ? .background : .inactive
        guard isLockEnabled else {
            return
        }
        isPrivacyBlanked = true
        isLocked = true
        if isBackground {
            lockGeneration &+= 1
            pendingAuthenticatedGeneration = nil
        } else if previousState == .active, !isAuthenticating {
            lockGeneration &+= 1
            pendingAuthenticatedGeneration = nil
        }
    }

    func handleSceneDidBecomeActive() {
        sceneState = .active
        if !isLockEnabled {
            isPrivacyBlanked = false
            isLocked = false
            pendingAuthenticatedGeneration = nil
            return
        }
        if let verifiedGeneration = pendingAuthenticatedGeneration,
           verifiedGeneration == lockGeneration {
            pendingAuthenticatedGeneration = nil
            isLocked = false
            isPrivacyBlanked = false
        }
    }

    @discardableResult
    func unlockSession() async -> Bool {
        guard isLockEnabled, isLocked else {
            isPrivacyBlanked = false
            isLocked = false
            return true
        }
        guard !isAuthenticating, sceneState == .active else {
            return false
        }
        let attemptGeneration = lockGeneration
        isAuthenticating = true
        defer { isAuthenticating = false }
        let outcome = await authPort.authenticate(reason: String(localized: "Unlock Vetro session"))
        guard attemptGeneration == lockGeneration, sceneState != .background else {
            isLocked = true
            isPrivacyBlanked = true
            return false
        }
        lastAuthOutcome = outcome
        guard outcome == .authenticated else {
            isLocked = true
            isPrivacyBlanked = true
            return false
        }
        if sceneState == .active {
            pendingAuthenticatedGeneration = nil
            isLocked = false
            isPrivacyBlanked = false
            return true
        }
        pendingAuthenticatedGeneration = attemptGeneration
        isLocked = true
        isPrivacyBlanked = true
        return false
    }

    func recordBlockedVideoFrame() {
        blockedFrameCount += 1
    }
}
