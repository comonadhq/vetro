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

    init(
        isPhoneIdiom: @escaping PhoneIdiomChecker = { UIDevice.current.userInterfaceIdiom == .phone },
        evaluateBiometrics: @escaping FreshBiometricEvaluator = MacUnlockBiometricAuthenticator.evaluateFreshLAContext,
        readBiometricState: @escaping BiometricStateReader = MacUnlockBiometricAuthenticator.readEnrolledState
    ) {
        self.isPhoneIdiom = isPhoneIdiom
        self.evaluateBiometrics = evaluateBiometrics
        self.readBiometricState = readBiometricState
    }

    var isSupportedDevice: Bool {
        isPhoneIdiom()
    }

    func biometricState() -> Data? {
        readBiometricState()
    }

    func checkPerson(reason: String) async -> BiometricUnlockClientOutcome {
        await evaluateBiometrics(reason)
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
