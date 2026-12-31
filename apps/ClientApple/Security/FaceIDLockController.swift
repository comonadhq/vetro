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
    func isLockedOut() -> Bool
    func authenticate(reason: String) async -> BiometricAuthOutcome
    func authenticateToUnlock(reason: String) async -> BiometricAuthOutcome
}

extension BiometricAuthPort {
    func authenticateToUnlock(reason: String) async -> BiometricAuthOutcome {
        await authenticate(reason: reason)
    }

    func isLockedOut() -> Bool {
        false
    }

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

    func isLockedOut() -> Bool {
        let context = LAContext()
        var error: NSError?
        return !context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
            && error?.code == LAError.biometryLockout.rawValue
    }

    static func unlockPolicy(after problem: LAError.Code?) -> LAPolicy {
        problem == .biometryNotEnrolled ? .deviceOwnerAuthentication : .deviceOwnerAuthenticationWithBiometrics
    }

    func authenticate(reason: String) async -> BiometricAuthOutcome {
        await evaluate(.deviceOwnerAuthenticationWithBiometrics, reason: reason)
    }

    func authenticateToUnlock(reason: String) async -> BiometricAuthOutcome {
        var error: NSError?
        _ = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        let problem = error.flatMap { LAError.Code(rawValue: $0.code) }
        return await evaluate(Self.unlockPolicy(after: problem), reason: reason)
    }

    private func evaluate(_ policy: LAPolicy, reason: String) async -> BiometricAuthOutcome {
        let context = LAContext()
        let canEvaluate = context.canEvaluatePolicy(policy, error: nil)
        let presentation = biometryPresentation(LAContextBiometryType(context.biometryType))
        guard canEvaluate else {
            return .unavailable(String(localized: presentation.problem(isLockedOut: isLockedOut())))
        }
        do {
            let success = try await context.evaluatePolicy(policy, localizedReason: reason)
            return success ? .authenticated : .failed(String(localized: presentation.failedMessage))
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .appCancel, .systemCancel:
                return .cancelled
            case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet:
                return .unavailable(String(localized: presentation.problem(isLockedOut: false)))
            case .biometryLockout:
                return .unavailable(String(localized: presentation.problem(isLockedOut: true)))
            default:
                return .failed(String(localized: presentation.failedMessage))
            }
        } catch {
            return .failed(String(localized: presentation.failedMessage))
        }
    }
}

protocol ClientPreferenceBackend: Sendable {
    func bool(forKey key: String) -> Bool
    @discardableResult func set(_ value: Bool, forKey key: String) -> Bool
}

struct UserDefaultsClientPreferenceBackend: ClientPreferenceBackend {
    func bool(forKey key: String) -> Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    @discardableResult
    func set(_ value: Bool, forKey key: String) -> Bool {
        UserDefaults.standard.set(value, forKey: key)
        return true
    }
}

struct AppLockPreferenceBackend: ClientPreferenceBackend {
    private static let service = "uk.co.comonad.vetro.client.app-lock"

    private let keychain: any ClientKeychainBackend
    private let preferences: any ClientPreferenceBackend

    init(
        keychain: any ClientKeychainBackend = SystemClientKeychainBackend(),
        preferences: any ClientPreferenceBackend = UserDefaultsClientPreferenceBackend()
    ) {
        self.keychain = keychain
        self.preferences = preferences
    }

    func bool(forKey key: String) -> Bool {
        do {
            guard try keychain.readData(service: Self.service, account: key) == nil else {
                return true
            }
        } catch {
            return true
        }
        guard preferences.bool(forKey: key) else {
            return false
        }
        set(true, forKey: key)
        return true
    }

    @discardableResult
    func set(_ value: Bool, forKey key: String) -> Bool {
        do {
            if value {
                try keychain.writeData(Data([1]), service: Self.service, account: key)
            } else {
                try keychain.deleteData(service: Self.service, account: key)
            }
        } catch {
            return false
        }
        return preferences.set(value, forKey: key)
    }
}

final class InMemoryClientPreferenceBackend: ClientPreferenceBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var flags: [String: Bool] = [:]

    func bool(forKey key: String) -> Bool {
        lock.withLock { flags[key] ?? false }
    }

    @discardableResult
    func set(_ value: Bool, forKey key: String) -> Bool {
        lock.withLock { flags[key] = value }
        return true
    }
}

enum PrivacySceneState: Equatable, Sendable {
    case active
    case inactive
    case background
}

private enum PendingAuthenticatedAction: Equatable, Sendable {
    case unlock(generation: UInt64)
    case disableLock(generation: UInt64)

    var generation: UInt64 {
        switch self {
        case let .unlock(generation), let .disableLock(generation):
            generation
        }
    }
}

@MainActor
@Observable
final class FaceIDLockController {
    static let preferenceKey = "uk.co.comonad.vetro.client.faceIDLockEnabled"

    private(set) var isLockEnabled: Bool
    private(set) var isPrivacyBlanked: Bool
    private(set) var isLocked: Bool
    private(set) var sceneState: PrivacySceneState
    private(set) var isAuthenticating = false
    private(set) var lastAuthOutcome: BiometricAuthOutcome?
    private(set) var blockedFrameCount = 0
    private(set) var canUseBiometrics: Bool

    private let authPort: any BiometricAuthPort
    private let preferences: any ClientPreferenceBackend
    private(set) var lockGeneration: UInt64 = 0
    private var pendingAuthenticatedAction: PendingAuthenticatedAction?
    private var consumedPromptDeactivation = false
    private var activeExternalPromptToken: UUID?
    private var consumedExternalPromptDeactivation = false

    init(
        authPort: any BiometricAuthPort = LocalAuthenticationBiometricPort(),
        preferences: any ClientPreferenceBackend = AppLockPreferenceBackend(),
        initialSceneState: PrivacySceneState = .active
    ) {
        self.authPort = authPort
        self.preferences = preferences
        sceneState = initialSceneState
        canUseBiometrics = authPort.canEvaluateBiometrics()
        let enabled = preferences.bool(forKey: Self.preferenceKey)
        isLockEnabled = enabled
        isLocked = enabled
        isPrivacyBlanked = enabled
    }

    var shouldBlockVideoFrames: Bool {
        isPrivacyBlanked || isLocked
    }

    var lockPresentation: BiometryPresentation {
        biometryPresentation(authPort.biometryType())
    }

    var biometryProblem: LocalizedStringResource {
        lockPresentation.problem(isLockedOut: authPort.isLockedOut())
    }

    @discardableResult
    func enableLock() -> Bool {
        guard !isLocked, sceneState == .active, !isAuthenticating else {
            return false
        }
        guard !isLockEnabled else {
            return true
        }
        guard authPort.canEvaluateBiometrics() else {
            lastAuthOutcome = .unavailable(String(localized: biometryProblem))
            return false
        }
        return saveLockEnabled(true)
    }

    @discardableResult
    func disableLock() async -> Bool {
        guard !isLocked, sceneState == .active, !isAuthenticating else {
            return false
        }
        guard isLockEnabled else {
            return true
        }
        guard authPort.canEvaluateBiometrics() else {
            lastAuthOutcome = .unavailable(String(localized: biometryProblem))
            return false
        }
        let attemptGeneration = lockGeneration
        isAuthenticating = true
        consumedPromptDeactivation = false
        defer {
            isAuthenticating = false
            consumedPromptDeactivation = false
        }
        let outcome = await authPort.authenticate(reason: String(localized: "Turn off App Lock"))
        guard isLockEnabled, attemptGeneration == lockGeneration, sceneState != .background else {
            if isLockEnabled {
                isLocked = true
                isPrivacyBlanked = true
            }
            return false
        }
        lastAuthOutcome = outcome
        guard outcome == .authenticated else {
            if sceneState != .active {
                isLocked = true
                isPrivacyBlanked = true
            }
            return false
        }
        if sceneState == .active {
            return saveLockEnabled(false)
        }
        pendingAuthenticatedAction = .disableLock(generation: attemptGeneration)
        isLocked = true
        isPrivacyBlanked = true
        return false
    }

    func beginExternalBiometricPrompt() -> UUID? {
        guard isLockEnabled, !isLocked, sceneState == .active, !isAuthenticating,
              activeExternalPromptToken == nil else {
            return nil
        }
        let token = UUID()
        activeExternalPromptToken = token
        consumedExternalPromptDeactivation = false
        return token
    }

    func endExternalBiometricPrompt(_ token: UUID?, ownerApproved: Bool) -> Bool {
        guard let token, activeExternalPromptToken == token else {
            return false
        }
        activeExternalPromptToken = nil
        consumedExternalPromptDeactivation = false
        guard isLockEnabled, sceneState != .active else {
            return false
        }
        if sceneState == .inactive {
            isPrivacyBlanked = false
            isLocked = false
            return false
        }
        isPrivacyBlanked = true
        isLocked = true
        lockGeneration &+= 1
        pendingAuthenticatedAction = ownerApproved ? .unlock(generation: lockGeneration) : nil
        return true
    }

    func handleSceneWillDeactivateOrBackground(
        isBackground: Bool = false,
        preservesActiveOverlay: Bool = false
    ) {
        let previousState = sceneState
        sceneState = isBackground ? .background : .inactive
        guard isLockEnabled else {
            return
        }
        if !isBackground, !isLocked {
            if preservesActiveOverlay {
                return
            }
            if previousState == .active,
               activeExternalPromptToken != nil,
               !consumedExternalPromptDeactivation {
                consumedExternalPromptDeactivation = true
                return
            }
            if previousState == .inactive {
                return
            }
        }
        activeExternalPromptToken = nil
        consumedExternalPromptDeactivation = false
        isPrivacyBlanked = true
        isLocked = true
        if isBackground {
            lockGeneration &+= 1
            pendingAuthenticatedAction = nil
        } else if previousState == .active {
            if isAuthenticating, !consumedPromptDeactivation {
                consumedPromptDeactivation = true
            } else {
                lockGeneration &+= 1
                pendingAuthenticatedAction = nil
            }
        }
    }

    @discardableResult
    func handleSceneDidBecomeActive() -> Bool {
        canUseBiometrics = authPort.canEvaluateBiometrics()
        sceneState = .active
        if isLocked, !preferences.bool(forKey: Self.preferenceKey) {
            isLockEnabled = false
        }
        if !isLockEnabled {
            isPrivacyBlanked = false
            isLocked = false
            pendingAuthenticatedAction = nil
            return false
        }
        guard let pending = pendingAuthenticatedAction,
              pending.generation == lockGeneration
        else {
            return false
        }
        switch pending {
        case .unlock:
            pendingAuthenticatedAction = nil
            isLocked = false
            isPrivacyBlanked = false
            return true
        case .disableLock:
            pendingAuthenticatedAction = nil
            _ = saveLockEnabled(false)
            return false
        }
    }

    @discardableResult
    func unlockSession() async -> Bool {
        guard !isAuthenticating else {
            return false
        }
        guard isLockEnabled, isLocked else {
            isPrivacyBlanked = false
            isLocked = false
            return true
        }
        guard sceneState == .active else {
            return false
        }
        let attemptGeneration = lockGeneration
        isAuthenticating = true
        consumedPromptDeactivation = false
        defer {
            isAuthenticating = false
            consumedPromptDeactivation = false
        }
        let outcome = await authPort.authenticateToUnlock(reason: String(localized: "Unlock Vetro session"))
        guard isLockEnabled, attemptGeneration == lockGeneration, sceneState != .background else {
            isLocked = isLockEnabled
            isPrivacyBlanked = isLockEnabled
            return false
        }
        lastAuthOutcome = outcome
        guard outcome == .authenticated else {
            isLocked = true
            isPrivacyBlanked = true
            return false
        }
        if sceneState == .active {
            pendingAuthenticatedAction = nil
            isLocked = false
            isPrivacyBlanked = false
            return true
        }
        pendingAuthenticatedAction = .unlock(generation: attemptGeneration)
        isLocked = true
        isPrivacyBlanked = true
        return false
    }

    private func saveLockEnabled(_ enabled: Bool) -> Bool {
        guard preferences.set(enabled, forKey: Self.preferenceKey) else {
            lastAuthOutcome = .failed(String(localized: "Vetro could not save the App Lock setting. Try again."))
            return false
        }
        isLockEnabled = enabled
        if !enabled {
            isPrivacyBlanked = false
            isLocked = false
        }
        lastAuthOutcome = nil
        return true
    }

    func recordBlockedVideoFrame() {
        blockedFrameCount += 1
    }
}
