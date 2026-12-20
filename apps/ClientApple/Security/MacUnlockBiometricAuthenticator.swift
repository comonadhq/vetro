import CoreProtocol
import Foundation
import LocalAuthentication
import UIKit

@MainActor
final class MacUnlockBiometricAuthenticator {
    typealias PhoneIdiomChecker = @MainActor @Sendable () -> Bool
    typealias FreshBiometricEvaluator = @Sendable (String) async -> BiometricUnlockClientOutcome

    private let isPhoneIdiom: PhoneIdiomChecker
    private let evaluateBiometrics: FreshBiometricEvaluator

    init(
        isPhoneIdiom: @escaping PhoneIdiomChecker = { UIDevice.current.userInterfaceIdiom == .phone },
        evaluateBiometrics: @escaping FreshBiometricEvaluator = MacUnlockBiometricAuthenticator.evaluateFreshLAContext
    ) {
        self.isPhoneIdiom = isPhoneIdiom
        self.evaluateBiometrics = evaluateBiometrics
    }

    var isSupportedDevice: Bool {
        isPhoneIdiom()
    }

    func buildApproval(
        for challenge: UnlockChallengePayload,
        hostName: String
    ) async -> UnlockApprovalPayload? {
        guard isSupportedDevice else {
            return nil
        }
        let reason = String(localized: "Unlock \(hostName)")
        let outcome = await evaluateBiometrics(reason)
        return try? UnlockApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: outcome
        )
    }

    nonisolated static func evaluateFreshLAContext(reason: String) async -> BiometricUnlockClientOutcome {
        let context = LAContext()
        context.touchIDAuthenticationAllowableReuseDuration = 0
        context.localizedFallbackTitle = ""
        var availabilityError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &availabilityError) else {
            return .unavailable
        }
        do {
            let authenticated = try await context.evaluatePolicy(
                .deviceOwnerAuthenticationWithBiometrics,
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
    }
}
