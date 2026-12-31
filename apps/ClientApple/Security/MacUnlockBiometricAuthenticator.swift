import CoreProtocol
import Foundation
import LocalAuthentication
import UIKit

@MainActor
final class MacUnlockBiometricAuthenticator {
    typealias PhoneIdiomChecker = @MainActor @Sendable () -> Bool
    typealias FreshBiometricEvaluator = @Sendable (String) async -> BiometricUnlockClientOutcome
    typealias BiometricStateReader = @Sendable () -> Data?

    private let isPhoneIdiom: PhoneIdiomChecker
    private let evaluateBiometrics: FreshBiometricEvaluator
    private let readBiometricState: BiometricStateReader
    private let tokenStore: (any PairingBiometricTokenStoring)?

    init(
        isPhoneIdiom: @escaping PhoneIdiomChecker = { UIDevice.current.userInterfaceIdiom == .phone },
        evaluateBiometrics: FreshBiometricEvaluator? = nil,
        readBiometricState: BiometricStateReader? = nil,
        tokenStore: (any PairingBiometricTokenStoring)? = nil
    ) {
        self.isPhoneIdiom = isPhoneIdiom
        let usesLegacyTestClosures = evaluateBiometrics != nil || readBiometricState != nil
        self.evaluateBiometrics = evaluateBiometrics ?? MacUnlockBiometricAuthenticator.evaluateFreshLAContext
        self.readBiometricState = readBiometricState ?? MacUnlockBiometricAuthenticator.readEnrolledState
        self.tokenStore = tokenStore ?? (usesLegacyTestClosures ? nil : SystemPairingBiometricTokenStore())
    }

    var isSupportedDevice: Bool {
        isPhoneIdiom()
    }

    var usesBiometricTokenStore: Bool {
        tokenStore != nil
    }

    var pairingTokenStore: (any PairingBiometricTokenStoring)? {
        tokenStore
    }

    var isBiometryAvailable: Bool {
        readBiometricState() != nil
    }

    func biometricState() -> Data? {
        readBiometricState()
    }

    func enrollBiometricToken(forHostPublicKeyHex hostPublicKeyHex: String) -> Bool {
        guard let tokenStore else {
            return false
        }
        return tokenStore.enrollToken(forHostPublicKeyHex: hostPublicKeyHex)
    }

    func hasValidBiometricToken(forHostPublicKeyHex hostPublicKeyHex: String) -> Bool {
        guard let tokenStore else {
            return false
        }
        return tokenStore.hasValidToken(forHostPublicKeyHex: hostPublicKeyHex)
    }

    func deleteBiometricToken(forHostPublicKeyHex hostPublicKeyHex: String) {
        tokenStore?.deleteToken(forHostPublicKeyHex: hostPublicKeyHex)
    }

    func checkPerson(reason: String) async -> BiometricUnlockClientOutcome {
        await evaluateBiometrics(reason)
    }

    func checkPerson(
        forHostPublicKeyHex hostPublicKeyHex: String?,
        binding: PairingBiometricBinding,
        reason: String
    ) async -> PairingBiometricCheckOutcome {
        if binding.isCurrentSetToken, let hostPublicKeyHex, let tokenStore {
            let outcome = await tokenStore.verifyFreshToken(forHostPublicKeyHex: hostPublicKeyHex, reason: reason)
            if outcome == .biometricsChanged {
                tokenStore.deleteToken(forHostPublicKeyHex: hostPublicKeyHex)
            }
            return outcome
        }
        return await PairingBiometricCheckOutcome(evaluateBiometrics(reason))
    }

    func buildApproval(
        for challenge: UnlockChallengePayload,
        hostName: String,
        hostPublicKeyHex: String? = nil,
        binding: PairingBiometricBinding = .none
    ) async -> (payload: UnlockApprovalPayload?, outcome: PairingBiometricCheckOutcome) {
        guard isSupportedDevice else {
            return (nil, .unavailable)
        }
        let reason = String(localized: "Unlock \(hostName)")
        let outcome = await checkPerson(
            forHostPublicKeyHex: hostPublicKeyHex,
            binding: binding,
            reason: reason
        )
        let payload = try? UnlockApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: outcome.unlockOutcome
        )
        return (payload, outcome)
    }

    nonisolated static func readEnrolledState() -> Data? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return nil
        }
        return context.domainState.biometry.stateHash
    }

    nonisolated static func evaluateFreshLAContext(reason: String) async -> BiometricUnlockClientOutcome {
        let check = FreshBiometricCheck()
        let contextBox = SendableLAContextBox(check.makeContext())
        var availabilityError: NSError?
        guard contextBox.context.canEvaluatePolicy(check.policy, error: &availabilityError) else {
            return .unavailable
        }
        return await withTaskCancellationHandler {
            do {
                let authenticated = try await contextBox.context.evaluatePolicy(
                    check.policy,
                    localizedReason: reason
                )
                return authenticated ? .authenticated : .failed
            } catch let error as LAError {
                switch error.code {
                case .userCancel, .appCancel, .systemCancel:
                    return .cancelled
                case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet:
                    return .unavailable
                default:
                    return .failed
                }
            } catch {
                return .failed
            }
        } onCancel: {
            contextBox.context.invalidate()
        }
    }
}

struct FreshBiometricCheck {
    let policy = LAPolicy.deviceOwnerAuthenticationWithBiometrics

    func makeContext() -> LAContext {
        let context = LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = 0
        context.localizedFallbackTitle = ""
        return context
    }
}

private final class SendableLAContextBox: @unchecked Sendable {
    let context: LAContext

    init(_ context: LAContext) {
        self.context = context
    }
}
