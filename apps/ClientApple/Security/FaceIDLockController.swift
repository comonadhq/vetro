import Foundation
import LocalAuthentication
import Observation

enum BiometricAuthOutcome: Equatable, Sendable {
    case authenticated
    case passcode
    case cancelled
    case interrupted
    case lockedOut
    case unavailable(String)
    case failed(String)
}

protocol BiometricAuthPort: Sendable {
    func biometryType() -> LAContextBiometryType
    func canEvaluateBiometrics() -> Bool
    func isLockedOut() -> Bool
    func authenticate(reason: String) async -> BiometricAuthOutcome
    func authenticateToUnlock(reason: String) async -> BiometricAuthOutcome
    func authenticateWithPasscode(reason: String) async -> BiometricAuthOutcome
}

extension BiometricAuthPort {
    func authenticateToUnlock(reason: String) async -> BiometricAuthOutcome {
        await authenticate(reason: reason)
    }

    func authenticateWithPasscode(reason _: String) async -> BiometricAuthOutcome {
        .cancelled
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

    func authenticateWithPasscode(reason: String) async -> BiometricAuthOutcome {
        guard let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .devicePasscode, nil
        ) else {
            return .cancelled
        }
        let isOwner = try? await LAContext().evaluateAccessControl(
            access,
            operation: .useItem,
            localizedReason: reason
        )
        return isOwner == true ? .passcode : .cancelled
    }

    private func evaluate(_ policy: LAPolicy, reason: String) async -> BiometricAuthOutcome {
        let context = LAContext()
        if policy == .deviceOwnerAuthenticationWithBiometrics {
            context.localizedFallbackTitle = ""
        }
        let canEvaluate = context.canEvaluatePolicy(policy, error: nil)
        let presentation = biometryPresentation(LAContextBiometryType(context.biometryType))
        guard canEvaluate else {
            return isLockedOut() ? .lockedOut : .unavailable(String(localized: presentation.unavailableMessage))
        }
        do {
            let success = try await context.evaluatePolicy(policy, localizedReason: reason)
            return success ? .authenticated : .failed(String(localized: presentation.failedMessage))
        } catch let error as LAError {
            switch error.code {
            case .userCancel:
                return .cancelled
            case .appCancel, .systemCancel:
                return .interrupted
            case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet:
                return .unavailable(String(localized: presentation.unavailableMessage))
            case .biometryLockout:
                return .lockedOut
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

@MainActor
@Observable
final class FaceIDLockController {
    private enum Attempt: Equatable {
        case unlock
        case confirm
        case confirmed
    }

    static let preferenceKey = "uk.co.comonad.vetro.client.faceIDLockEnabled"
    static let longestInterruption = Duration.seconds(60)
    private static let mostAutomaticPrompts = 2
    private static let returnLimit = Duration.seconds(1)

    private(set) var isLockEnabled: Bool
    private(set) var isLocked: Bool
    private(set) var sceneState: PrivacySceneState
    private(set) var lastAuthOutcome: BiometricAuthOutcome?
    private(set) var blockedFrameCount = 0
    private(set) var canUseBiometrics: Bool
    private(set) var lockGeneration: UInt64 = 0

    private let authPort: any BiometricAuthPort
    private let preferences: any ClientPreferenceBackend
    private let now: @MainActor () -> ContinuousClock.Instant
    private var attempt: Attempt?
    private var absences = 0
    private var matchedGeneration: UInt64?
    private var automaticPrompts = 0
    private var interruptions = 0
    private var interruptedAt: ContinuousClock.Instant?

    init(
        authPort: any BiometricAuthPort = LocalAuthenticationBiometricPort(),
        preferences: any ClientPreferenceBackend = AppLockPreferenceBackend(),
        initialSceneState: PrivacySceneState = .active,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
    ) {
        self.authPort = authPort
        self.preferences = preferences
        self.now = now
        sceneState = initialSceneState
        canUseBiometrics = authPort.canEvaluateBiometrics()
        let enabled = preferences.bool(forKey: Self.preferenceKey)
        isLockEnabled = enabled
        isLocked = enabled
    }

    var isAuthenticating: Bool {
        attempt != nil
    }

    var isConfirmingPerson: Bool {
        attempt == .confirm
    }

    var canUnlockByItself: Bool {
        isLockEnabled && isLocked && sceneState == .active && attempt == nil
            && automaticPrompts <= interruptions && automaticPrompts < Self.mostAutomaticPrompts
    }

    var shouldBlockVideoFrames: Bool {
        isLocked
    }

    var lockPresentation: BiometryPresentation {
        biometryPresentation(authPort.biometryType())
    }

    var biometryProblem: LocalizedStringResource {
        lockPresentation.problem(isLockedOut: authPort.isLockedOut())
    }

    @discardableResult
    func saveLockEnabled(_ enabled: Bool) -> Bool {
        guard preferences.set(enabled, forKey: Self.preferenceKey) else {
            lastAuthOutcome = .failed(String(localized: "Vetro could not save the App Lock setting. Try again."))
            return false
        }
        isLockEnabled = enabled
        if !enabled {
            isLocked = false
        }
        lastAuthOutcome = nil
        return true
    }

    func confirmPerson(reason: LocalizedStringResource) async -> Bool {
        guard !isLocked, sceneState == .active, attempt == nil else {
            return false
        }
        guard authPort.canEvaluateBiometrics() else {
            lastAuthOutcome = authPort.isLockedOut()
                ? .lockedOut : .unavailable(String(localized: lockPresentation.unavailableMessage))
            return false
        }
        let absence = absences
        attempt = .confirm
        defer { attempt = nil }
        let outcome = await authPort.authenticate(reason: String(localized: reason))
        attempt = .confirmed
        let end = ContinuousClock.now + Self.returnLimit
        while outcome == .authenticated, sceneState == .inactive, end > .now, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(25))
        }
        guard absence == absences, sceneState != .background, !Task.isCancelled else {
            return false
        }
        lastAuthOutcome = outcome
        return outcome == .authenticated && sceneState == .active
    }

    @discardableResult
    func unlockSession(byItself: Bool = false, withPasscode: Bool = false) async -> Bool {
        guard attempt == nil, !byItself || canUnlockByItself else {
            return false
        }
        guard isLockEnabled, isLocked else {
            isLocked = false
            return true
        }
        guard sceneState == .active else {
            return false
        }
        if byItself {
            automaticPrompts += 1
        }
        let generation = lockGeneration
        attempt = .unlock
        let reason = String(localized: "Unlock Vetro")
        let outcome = withPasscode
            ? await authPort.authenticateWithPasscode(reason: reason)
            : await authPort.authenticateToUnlock(reason: reason)
        attempt = nil
        guard generation == lockGeneration, sceneState != .background else {
            return false
        }
        lastAuthOutcome = outcome
        guard outcome == .authenticated || outcome == .passcode else {
            if outcome == .interrupted, byItself {
                interruptions += 1
            }
            return false
        }
        guard sceneState == .active else {
            matchedGeneration = generation
            interruptedAt = now()
            return false
        }
        isLocked = false
        return true
    }

    func startInterruption() {
        if sceneState == .inactive, interruptedAt == nil {
            interruptedAt = now()
        }
    }

    func forgetProblem() {
        if attempt == nil, !isLocked {
            lastAuthOutcome = nil
        }
    }

    func handleSceneWillDeactivateOrBackground(isBackground: Bool = false, isQuestionOpen: Bool = false) {
        let wasActive = sceneState == .active
        sceneState = isBackground ? .background : .inactive
        guard isBackground else {
            if wasActive {
                interruptedAt = isQuestionOpen ? nil : now()
            }
            return
        }
        interruptedAt = nil
        startNewLock()
    }

    @discardableResult
    func handleSceneDidBecomeActive() -> Bool {
        let wasLong = interruptedAt.map { $0.duration(to: now()) >= Self.longestInterruption } ?? false
        interruptedAt = nil
        canUseBiometrics = authPort.canEvaluateBiometrics()
        sceneState = .active
        if isLocked, !preferences.bool(forKey: Self.preferenceKey) {
            isLockEnabled = false
            isLocked = false
        }
        let hasMatch = !wasLong && matchedGeneration == lockGeneration
        matchedGeneration = nil
        if hasMatch, isLocked {
            isLocked = false
            return true
        }
        if wasLong, isLockEnabled, !isLocked {
            startNewLock()
        }
        return false
    }

    func recordBlockedVideoFrame() {
        blockedFrameCount += 1
    }

    private func startNewLock() {
        absences += 1
        lastAuthOutcome = nil
        guard isLockEnabled else {
            return
        }
        lockGeneration &+= 1
        matchedGeneration = nil
        automaticPrompts = 0
        interruptions = 0
        isLocked = true
    }
}
