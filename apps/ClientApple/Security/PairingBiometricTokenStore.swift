import CoreProtocol
import CryptoKit
import Foundation
import LocalAuthentication
import Security

enum PairingBiometricBinding: Equatable, Hashable, Sendable {
    case none
    case legacyStateHash(Data)
    case currentSetToken(stateHash: Data?)

    var isCurrentSetToken: Bool {
        if case .currentSetToken = self {
            return true
        }
        return false
    }

    var legacyStateHashData: Data? {
        if case let .legacyStateHash(data) = self {
            return data
        }
        return nil
    }
}

enum PairingBiometricCheckOutcome: Equatable, Sendable {
    case authenticated
    case cancelled
    case unavailable
    case failed
    case biometricsChanged

    init(_ legacyOutcome: BiometricUnlockClientOutcome) {
        switch legacyOutcome {
        case .authenticated:
            self = .authenticated
        case .cancelled:
            self = .cancelled
        case .unavailable:
            self = .unavailable
        case .failed:
            self = .failed
        }
    }

    var unlockOutcome: BiometricUnlockClientOutcome {
        switch self {
        case .authenticated:
            .authenticated
        case .cancelled:
            .cancelled
        case .unavailable:
            .unavailable
        case .failed, .biometricsChanged:
            .failed
        }
    }
}

protocol PairingBiometricTokenStoring: Sendable {
    func enrollToken(forHostPublicKeyHex hostPublicKeyHex: String) -> Bool
    func hasValidToken(forHostPublicKeyHex hostPublicKeyHex: String) -> Bool
    func deleteToken(forHostPublicKeyHex hostPublicKeyHex: String)
    func verifyFreshToken(forHostPublicKeyHex hostPublicKeyHex: String, reason: String) async
        -> PairingBiometricCheckOutcome
}

struct SystemPairingBiometricTokenStore: PairingBiometricTokenStoring {
    typealias KeychainCopyMatching = @Sendable (CFDictionary, UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus

    static let defaultService = "uk.co.comonad.vetro.client.pairing-biometrics"
    static let tokenByteCount = 32

    private let service: String
    private let copyMatching: KeychainCopyMatching

    init(
        service: String = SystemPairingBiometricTokenStore.defaultService,
        copyMatching: @escaping KeychainCopyMatching = { SecItemCopyMatching($0, $1) }
    ) {
        self.service = service
        self.copyMatching = copyMatching
    }

    func enrollToken(forHostPublicKeyHex hostPublicKeyHex: String) -> Bool {
        let probe = LAContext()
        guard probe.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return false
        }
        var accessError: Unmanaged<CFError>?
        guard let accessControl = SecAccessControlCreateWithFlags(
            nil,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            .biometryCurrentSet,
            &accessError
        ) else {
            return false
        }
        deleteToken(forHostPublicKeyHex: hostPublicKeyHex)
        var tokenBytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        defer {
            tokenBytes.resetBytes(in: 0 ..< tokenBytes.count)
        }
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: hostPublicKeyHex,
            kSecValueData as String: tokenBytes,
            kSecAttrAccessControl as String: accessControl
        ]
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    func hasValidToken(forHostPublicKeyHex hostPublicKeyHex: String) -> Bool {
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: hostPublicKeyHex,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context
        ]
        var result: CFTypeRef?
        let status = copyMatching(query as CFDictionary, &result)
        return status == errSecSuccess || status == errSecInteractionNotAllowed
    }

    func deleteToken(forHostPublicKeyHex hostPublicKeyHex: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: hostPublicKeyHex
        ]
        _ = SecItemDelete(query as CFDictionary)
    }

    func verifyFreshToken(
        forHostPublicKeyHex hostPublicKeyHex: String,
        reason: String
    ) async -> PairingBiometricCheckOutcome {
        let check = FreshBiometricCheck()
        let context = check.makeContext()
        context.localizedReason = reason
        var availabilityError: NSError?
        guard context.canEvaluatePolicy(check.policy, error: &availabilityError) else {
            return .unavailable
        }
        let contextBox = SendableTokenLAContextBox(context)
        let serviceName = service
        return await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                Self.readProtectedToken(
                    service: serviceName,
                    account: hostPublicKeyHex,
                    context: contextBox.context
                )
            }.value
        } onCancel: {
            contextBox.context.invalidate()
        }
    }

    private static func readProtectedToken(
        service: String,
        account: String,
        context: LAContext
    ) -> PairingBiometricCheckOutcome {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: context
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard var data = result as? Data, data.count == tokenByteCount else {
                return .failed
            }
            data.resetBytes(in: 0 ..< data.count)
            return .authenticated
        case errSecItemNotFound:
            return .biometricsChanged
        case errSecUserCanceled:
            return .cancelled
        case errSecInteractionNotAllowed:
            return .unavailable
        case errSecAuthFailed:
            var error: NSError?
            let probe = LAContext()
            if !probe.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error),
               let code = error.flatMap({ LAError.Code(rawValue: $0.code) }),
               [.biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet].contains(code) {
                return .unavailable
            }
            return .failed
        default:
            return .failed
        }
    }
}

private final class SendableTokenLAContextBox: @unchecked Sendable {
    let context: LAContext

    init(_ context: LAContext) {
        self.context = context
    }
}
