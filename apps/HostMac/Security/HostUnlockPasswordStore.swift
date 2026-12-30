import CoreProtocol
import CryptoKit
import Foundation
import InputEngine
import NetworkAdapters
import Synchronization

enum HostUnlockPasswordStoreError: Error, Equatable, Sendable {
    case emptyPassword
    case keychainUnavailable(String)
}

protocol HostUnlockPasswordStoring: Sendable {
    func hasStoredPassword() throws(HostUnlockPasswordStoreError) -> Bool
    func loadPassword() throws(HostUnlockPasswordStoreError) -> String?
    func savePassword(_ password: String) throws(HostUnlockPasswordStoreError)
    func erasePassword() throws(HostUnlockPasswordStoreError)
}

struct HostUnlockPasswordStore: HostUnlockPasswordStoring {
    static let defaultService = "uk.co.comonad.vetro.host.remote-unlock"
    static let defaultAccount = "login-password-v1"

    private let backend: any KeychainRecordBackend
    private let service: String
    private let account: String

    init(
        backend: any KeychainRecordBackend = SystemKeychainRecordBackend(),
        service: String = HostUnlockPasswordStore.defaultService,
        account: String = HostUnlockPasswordStore.defaultAccount
    ) {
        self.backend = backend
        self.service = service
        self.account = account
    }

    func hasStoredPassword() throws(HostUnlockPasswordStoreError) -> Bool {
        do {
            return try backend.hasData(service: service, account: account)
        } catch {
            throw .keychainUnavailable("Unlock secret is unavailable in the Mac Keychain")
        }
    }

    func loadPassword() throws(HostUnlockPasswordStoreError) -> String? {
        var bytes: Data
        do {
            guard let stored = try backend.readSecretData(service: service, account: account) else {
                return nil
            }
            bytes = stored
        } catch {
            throw .keychainUnavailable("Unlock secret is unavailable in the Mac Keychain")
        }
        defer {
            bytes.resetBytes(in: 0 ..< bytes.count)
        }
        guard let decoded = String(data: bytes, encoding: .utf8), !decoded.isEmpty else {
            throw .keychainUnavailable("Stored unlock secret could not be decoded")
        }
        return decoded
    }

    func savePassword(_ password: String) throws(HostUnlockPasswordStoreError) {
        guard !password.isEmpty else {
            throw .emptyPassword
        }
        var bytes = Data(password.utf8)
        defer {
            bytes.resetBytes(in: 0 ..< bytes.count)
        }
        do {
            try backend.writeData(
                bytes,
                service: service,
                account: account,
                accessibleAfterFirstUnlock: true
            )
        } catch {
            throw .keychainUnavailable("Could not save unlock secret to the Mac Keychain")
        }
    }

    func erasePassword() throws(HostUnlockPasswordStoreError) {
        do {
            try backend.deleteData(service: service, account: account)
        } catch {
            throw .keychainUnavailable("Could not erase unlock secret from the Mac Keychain")
        }
    }
}

final class InMemoryHostUnlockPasswordStore: HostUnlockPasswordStoring {
    private struct State {
        var password: String?
        var loadError: HostUnlockPasswordStoreError?
        var saveError: HostUnlockPasswordStoreError?
        var eraseError: HostUnlockPasswordStoreError?
    }

    private let state = Mutex<State>(State())

    init(initialPassword: String? = nil) {
        state.withLock { $0.password = initialPassword }
    }

    func setLoadError(_ error: HostUnlockPasswordStoreError?) {
        state.withLock { $0.loadError = error }
    }

    func setSaveError(_ error: HostUnlockPasswordStoreError?) {
        state.withLock { $0.saveError = error }
    }

    func setEraseError(_ error: HostUnlockPasswordStoreError?) {
        state.withLock { $0.eraseError = error }
    }

    func hasStoredPassword() throws(HostUnlockPasswordStoreError) -> Bool {
        try state.withLock { current throws(HostUnlockPasswordStoreError) in
            if let error = current.loadError {
                throw error
            }
            return current.password != nil
        }
    }

    func loadPassword() throws(HostUnlockPasswordStoreError) -> String? {
        try state.withLock { current throws(HostUnlockPasswordStoreError) in
            if let error = current.loadError {
                throw error
            }
            return current.password
        }
    }

    func savePassword(_ password: String) throws(HostUnlockPasswordStoreError) {
        guard !password.isEmpty else {
            throw .emptyPassword
        }
        try state.withLock { current throws(HostUnlockPasswordStoreError) in
            if let error = current.saveError {
                throw error
            }
            current.password = password
        }
    }

    func erasePassword() throws(HostUnlockPasswordStoreError) {
        try state.withLock { current throws(HostUnlockPasswordStoreError) in
            if let error = current.eraseError {
                throw error
            }
            current.password = nil
        }
    }
}

final class HostRemoteUnlockSettings: @unchecked Sendable {
    static let optInKey = "uk.co.comonad.vetro.host.remoteUnlockEnabled"
    static let promptFillKey = "uk.co.comonad.vetro.host.passwordPromptFillEnabled"
    static let pendingEraseKey = "uk.co.comonad.vetro.host.remoteUnlockPendingErase"

    private struct InMemoryState {
        var isOptedIn: Bool
        var isPromptFillEnabled: Bool
        var isPendingErase: Bool
    }

    private let defaults: UserDefaults?
    private let inMemoryState: Mutex<InMemoryState>?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        inMemoryState = nil
    }

    private init(initialOptIn: Bool, initialPromptFill: Bool, initialPendingErase: Bool) {
        defaults = nil
        inMemoryState = Mutex(InMemoryState(
            isOptedIn: initialOptIn,
            isPromptFillEnabled: initialPromptFill,
            isPendingErase: initialPendingErase
        ))
    }

    static func inMemory(
        isOptedIn: Bool = false,
        isPromptFillEnabled: Bool = false,
        isPendingErase: Bool = false
    ) -> HostRemoteUnlockSettings {
        HostRemoteUnlockSettings(
            initialOptIn: isOptedIn,
            initialPromptFill: isPromptFillEnabled,
            initialPendingErase: isPendingErase
        )
    }

    var isOptedIn: Bool {
        if let defaults {
            return defaults.bool(forKey: Self.optInKey)
        }
        return inMemoryState?.withLock(\.isOptedIn) ?? false
    }

    func setOptedIn(_ enabled: Bool) {
        if let defaults {
            defaults.set(enabled, forKey: Self.optInKey)
        } else {
            inMemoryState?.withLock { $0.isOptedIn = enabled }
        }
    }

    var isPromptFillEnabled: Bool {
        if let defaults {
            return defaults.bool(forKey: Self.promptFillKey)
        }
        return inMemoryState?.withLock(\.isPromptFillEnabled) ?? false
    }

    func setPromptFillEnabled(_ enabled: Bool) {
        if let defaults {
            defaults.set(enabled, forKey: Self.promptFillKey)
        } else {
            inMemoryState?.withLock { $0.isPromptFillEnabled = enabled }
        }
    }

    var isPendingErase: Bool {
        if let defaults {
            return defaults.bool(forKey: Self.pendingEraseKey)
        }
        return inMemoryState?.withLock(\.isPendingErase) ?? false
    }

    func setPendingErase(_ pending: Bool) {
        if let defaults {
            defaults.set(pending, forKey: Self.pendingEraseKey)
        } else {
            inMemoryState?.withLock { $0.isPendingErase = pending }
        }
    }
}

protocol HostScreenLockObserving: Sendable {
    func startObserving(onChange: @escaping @Sendable (Bool) -> Void)
    func stopObserving()
}

struct InertScreenLockObserver: HostScreenLockObserving {
    func startObserving(onChange _: @escaping @Sendable (Bool) -> Void) {}
    func stopObserving() {}
}

final class SystemScreenLockObserver: HostScreenLockObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: [NSObjectProtocol] = []

    deinit {
        stopObserving()
    }

    func startObserving(onChange: @escaping @Sendable (Bool) -> Void) {
        stopObserving()
        let center = DistributedNotificationCenter.default()
        let lockedToken = center.addObserver(
            forName: Notification.Name("com.apple.screenIsLocked"),
            object: nil,
            queue: nil
        ) { _ in
            onChange(true)
        }
        let unlockedToken = center.addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: nil
        ) { _ in
            onChange(false)
        }
        lock.withLock {
            tokens = [lockedToken, unlockedToken]
        }
    }

    func stopObserving() {
        let activeTokens = lock.withLock { () -> [NSObjectProtocol] in
            let current = tokens
            tokens = []
            return current
        }
        let center = DistributedNotificationCenter.default()
        for token in activeTokens {
            center.removeObserver(token)
        }
    }
}

enum HostUnlockPasswordTyper {
    static let returnKeyScancode: UInt16 = 0x24

    private struct TypingOptions {
        let submitReturn: Bool
        let secureInputActive: Bool
        let preReturnSettleDelay: Duration
        let settle: @MainActor (Duration) async -> Void
    }

    static func generateNonce() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    @MainActor
    static func typeLoginPassword(
        _ password: String,
        using injector: any HIDEventInjector,
        preReturnSettleDelay: Duration = .milliseconds(50),
        settle: @MainActor @escaping (Duration) async -> Void = { duration in
            try? await Task.sleep(for: duration)
        },
        isStillAuthorized: @MainActor () -> Bool
    ) async -> Bool {
        await typePassword(
            password,
            options: TypingOptions(
                submitReturn: true,
                secureInputActive: false,
                preReturnSettleDelay: preReturnSettleDelay,
                settle: settle
            ),
            using: injector,
            isStillAuthorized: isStillAuthorized
        )
    }

    @MainActor
    static func typePromptPassword(
        _ password: String,
        submitReturn: Bool,
        using injector: any HIDEventInjector,
        preReturnSettleDelay: Duration = .milliseconds(50),
        settle: @MainActor @escaping (Duration) async -> Void = { duration in
            try? await Task.sleep(for: duration)
        },
        isStillAuthorized: @MainActor () -> Bool
    ) async -> Bool {
        await typePassword(
            password,
            options: TypingOptions(
                submitReturn: submitReturn,
                secureInputActive: true,
                preReturnSettleDelay: preReturnSettleDelay,
                settle: settle
            ),
            using: injector,
            isStillAuthorized: isStillAuthorized
        )
    }

    @MainActor
    private static func typePassword(
        _ password: String,
        options: TypingOptions,
        using injector: any HIDEventInjector,
        isStillAuthorized: @MainActor () -> Bool
    ) async -> Bool {
        guard !password.isEmpty, !Task.isCancelled, isStillAuthorized() else {
            return false
        }
        do {
            try injector.inject(.modifierFlags([]), secureInputActive: options.secureInputActive)
            for scalar in password.unicodeScalars {
                guard !Task.isCancelled, isStillAuthorized() else {
                    return false
                }
                try injector.inject(.unicodeText(String(scalar)), secureInputActive: options.secureInputActive)
            }
            guard options.submitReturn else {
                return true
            }
            if options.preReturnSettleDelay > .zero {
                await options.settle(options.preReturnSettleDelay)
            }
            guard !Task.isCancelled, isStillAuthorized() else {
                return false
            }
            try injector.inject(
                .key(scancode: returnKeyScancode, isDown: true, modifiers: []),
                secureInputActive: options.secureInputActive
            )
            try injector.inject(
                .key(scancode: returnKeyScancode, isDown: false, modifiers: []),
                secureInputActive: options.secureInputActive
            )
            return true
        } catch {
            return false
        }
    }
}
