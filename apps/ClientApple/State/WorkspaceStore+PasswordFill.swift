import CoreProtocol
import Foundation

struct ClientPasswordFillRuntime {
    var promptTask: Task<Void, Never>?
    var timeoutTask: Task<Void, Never>?
    var externalPromptToken: UUID?
}

struct ClientPasswordFillState: Equatable, Sendable {
    var hostState: PasswordFillStatePayload?
    var activeRequestID: UUID?
    var activeRequestSessionToken: UUID?
    var activeTarget: PasswordFillTarget?
    var isAwaitingChallenge = false
    var isAuthenticating = false
    var isAwaitingHostResult = false
    var noticeMessage: LocalizedStringResource? { didSet { noticeCount += 1 } }
    private(set) var noticeCount = 0
    var isFailureNotice = false

    var isInProgress: Bool {
        isAwaitingChallenge || isAuthenticating || isAwaitingHostResult
    }
}

extension WorkspaceStore {
    var isPasswordPromptFillReadyOnMac: Bool {
        negotiatedProtocolFeatures?.contains(.passwordPromptFill) == true
            && passwordFillState.hostState?.isReady == true
    }

    var preferredPasswordFillTarget: PasswordFillTarget {
        screenState.macPrompt?.supportsBiometricPasswordFill == true ? .systemPrompt : .secureField
    }

    func canOfferBiometricPasswordFill(for target: PasswordFillTarget) -> Bool {
        guard connectionState.isConnected,
              isEffectiveInputEnabled,
              !faceIDLockController.shouldBlockVideoFrames,
              !isMacLocked,
              inputBlockReason == nil,
              isPasswordPromptFillReadyOnMac,
              passwordFillState.hostState?.isSecureInputActive == true
        else {
            return false
        }
        switch target {
        case .systemPrompt:
            return screenState.macPrompt?.supportsBiometricPasswordFill == true
        case .secureField:
            return screenState.macPrompt?.isPermissionPrompt != true
        }
    }

    var canOfferMacPasswordButtonInBar: Bool {
        canOfferBiometricPasswordFill(for: preferredPasswordFillTarget)
    }

    func dismissPasswordFillNotice() {
        passwordFillState.noticeMessage = nil
        passwordFillState.isFailureNotice = false
    }

    private func preparePasswordBarForBiometricPrompt() {
        phoneTyping.passwordInput?.clearAndForget()
        if let passwordInput = phoneTyping.passwordInput, passwordInput.isFirstResponder {
            passwordInput.leave(passwordInput.resignAsFirstResponder)
        }
    }

    @discardableResult
    func requestBiometricPasswordFill(target: PasswordFillTarget) async -> UUID? {
        guard canOfferBiometricPasswordFill(for: target),
              !passwordFillState.isInProgress,
              !macUnlockState.isInProgress,
              !isApprovalPromptOpen,
              !isCheckingWindowButton,
              isSceneActive
        else {
            return nil
        }
        if let refusal = passwordFillBiometricRefusal {
            passwordFillState.noticeMessage = refusal
            passwordFillState.isFailureNotice = true
            return nil
        }
        if needsBiometricCheckForMacAction {
            preparePasswordBarForBiometricPrompt()
        }
        let requestID = UUID()
        passwordFillState.activeRequestID = requestID
        passwordFillState.activeRequestSessionToken = activeSessionToken
        passwordFillState.activeTarget = target
        passwordFillState.isAwaitingChallenge = true
        passwordFillState.isAuthenticating = false
        passwordFillState.isAwaitingHostResult = false
        passwordFillState.noticeMessage = nil
        passwordFillState.isFailureNotice = false
        schedulePasswordFillTimeout(for: requestID, sessionToken: activeSessionToken)
        await sendControlMessage(.passwordFill(.requestChallenge(requestID: requestID, target: target)))
        return requestID
    }

    private var passwordFillBiometricRefusal: LocalizedStringResource? {
        guard case let .refused(state) = biometricDecisionForMacAction else {
            return nil
        }
        return Self.passwordFillRefusalNotice(for: state, unavailable: faceIDLockController.biometryProblem)
    }

    private static func passwordFillRefusalNotice(
        for state: PairingBiometrics,
        unavailable: LocalizedStringResource
    ) -> LocalizedStringResource? {
        switch state {
        case .same, .needsTokenVerification: nil
        case .unavailable: unavailable
        case .changed, .neverSaved: pairMacAgainForPasswordFillNotice
        }
    }

    func handleIncomingPasswordFill(_ message: PasswordFillMessage, token: UUID) async {
        guard activeSessionToken == token else {
            return
        }
        switch message {
        case let .state(state):
            passwordFillState.hostState = state
            if !state.isReady || !state.isSecureInputActive {
                cancelPendingPasswordFillFlow(clearNotice: false)
            }
            performPendingAlertActionIfReady()
        case let .challenge(challenge):
            await handleIncomingPasswordFillChallenge(challenge, token: token)
        case let .result(result):
            handleIncomingPasswordFillResult(result, token: token)
        case .requestChallenge, .submitApproval:
            break
        }
    }

    private func handleIncomingPasswordFillChallenge(
        _ challenge: PasswordFillChallengePayload,
        token: UUID
    ) async {
        guard activeSessionToken == token,
              passwordFillState.activeRequestSessionToken == token,
              passwordFillState.activeRequestID == challenge.requestID,
              passwordFillState.isAwaitingChallenge
        else {
            return
        }
        guard canOfferBiometricPasswordFill(for: challenge.target), isSceneActive else {
            cancelPendingPasswordFillFlow(clearNotice: false)
            if let cancelled = Self.passwordFillRefusal(of: challenge, outcome: .cancelled) {
                await sendControlMessage(.passwordFill(.submitApproval(cancelled)))
            }
            return
        }
        switch biometricDecisionForMacAction {
        case .proceedWithoutPrompt:
            await submitTrustedPasswordFillApproval(challenge, token: token)
            return
        case let .refused(state):
            cancelPendingPasswordFillFlow(clearNotice: false)
            passwordFillState.noticeMessage = Self.passwordFillRefusalNotice(
                for: state,
                unavailable: faceIDLockController.biometryProblem
            )
            passwordFillState.isFailureNotice = true
            if let cancelled = Self.passwordFillRefusal(of: challenge, outcome: .cancelled) {
                await sendControlMessage(.passwordFill(.submitApproval(cancelled)))
            }
            return
        case .requireFreshPrompt:
            break
        }
        preparePasswordBarForBiometricPrompt()
        let startLockGeneration = faceIDLockController.lockGeneration
        let hostName = macDisplayName
        let hostPublicKeyHex = activeConnectedHostPublicKeyHex
        let binding = activePairingBiometricBinding
        passwordFillRuntime.timeoutTask?.cancel()
        passwordFillRuntime.timeoutTask = nil
        passwordFillState.isAwaitingChallenge = false
        passwordFillState.isAuthenticating = true
        let promptToken = faceIDLockController.beginExternalBiometricPrompt()
        passwordFillRuntime.promptTask?.cancel()
        passwordFillRuntime.externalPromptToken = promptToken
        let request = PasswordFillPromptRequest(
            challenge: challenge,
            hostName: hostName,
            hostPublicKeyHex: hostPublicKeyHex,
            binding: binding,
            token: token,
            startLockGeneration: startLockGeneration,
            promptToken: promptToken
        )
        passwordFillRuntime.promptTask = Task<Void, Never> { @MainActor [weak self] in
            await self?.runBiometricPasswordFillPrompt(request)
        }
    }

    private func submitTrustedPasswordFillApproval(
        _ challenge: PasswordFillChallengePayload,
        token: UUID
    ) async {
        passwordFillRuntime.timeoutTask?.cancel()
        passwordFillRuntime.timeoutTask = nil
        passwordFillState.isAwaitingChallenge = false
        passwordFillState.isAuthenticating = false
        passwordFillState.isAwaitingHostResult = true
        schedulePasswordFillTimeout(for: challenge.requestID, sessionToken: token)
        if let approval = try? PasswordFillApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        ) {
            await sendControlMessage(.passwordFill(.submitApproval(approval)), while: { [weak self] in
                self?.pairingBiometrics == .same && self?.passwordFillState.activeRequestID == approval.requestID
            })
        }
    }

    private struct PasswordFillPromptRequest {
        let challenge: PasswordFillChallengePayload
        let hostName: String
        let hostPublicKeyHex: String?
        let binding: PairingBiometricBinding
        let token: UUID
        let startLockGeneration: UInt64
        let promptToken: UUID?
    }

    private func runBiometricPasswordFillPrompt(_ request: PasswordFillPromptRequest) async {
        let reason = String(localized: "Fill Mac password on \(request.hostName)")
        let checkOutcome = await macUnlockAuthenticator.checkPerson(
            forHostPublicKeyHex: request.hostPublicKeyHex,
            binding: request.binding,
            reason: reason
        )
        if checkOutcome == .authenticated {
            await refreshVerifiedBiometricStateHashIfNeeded(forHostPublicKeyHex: request.hostPublicKeyHex)
        }
        let approval = try? PasswordFillApprovalPayload(
            requestID: request.challenge.requestID,
            challengeID: request.challenge.challengeID,
            nonce: request.challenge.nonce,
            biometricOutcome: checkOutcome.unlockOutcome
        )
        let answer = answerPasswordFillChallenge(
            request.challenge,
            approval: approval,
            token: request.token,
            startLockGeneration: request.startLockGeneration
        )
        endBiometricPrompt(request.promptToken, ownerApproved: answer?.biometricOutcome == .authenticated)
        if passwordFillRuntime.externalPromptToken == request.promptToken {
            passwordFillRuntime.externalPromptToken = nil
        }
        if checkOutcome == .biometricsChanged, activeSessionToken == request.token {
            cancelPendingPasswordFillFlow(clearNotice: false)
            passwordFillState.noticeMessage = Self.pairMacAgainForPasswordFillNotice
            passwordFillState.isFailureNotice = true
        }
        if let answer {
            await sendControlMessage(.passwordFill(.submitApproval(answer)), while: { [weak self] in
                answer.biometricOutcome != .authenticated
                    || self?.passwordFillState.activeRequestID == answer.requestID
            })
        }
    }

    private func answerPasswordFillChallenge(
        _ challenge: PasswordFillChallengePayload,
        approval: PasswordFillApprovalPayload?,
        token: UUID,
        startLockGeneration: UInt64
    ) -> PasswordFillApprovalPayload? {
        let matchesActiveRequest = passwordFillState.activeRequestSessionToken == token
            && passwordFillState.activeRequestID == challenge.requestID
        let stillValid = activeSessionToken == token
            && matchesActiveRequest
            && canOfferBiometricPasswordFill(for: challenge.target)
            && pairingBiometrics == .same
            && faceIDLockController.lockGeneration == startLockGeneration
            && !Task.isCancelled

        guard stillValid else {
            let replacedByAnotherRequest = passwordFillState.activeRequestID != nil && !matchesActiveRequest
            if matchesActiveRequest {
                cancelPendingPasswordFillFlow(clearNotice: false)
            }
            guard activeSessionToken == token, !replacedByAnotherRequest else {
                return nil
            }
            return Self.passwordFillRefusal(of: challenge, outcome: .cancelled)
        }
        passwordFillState.isAuthenticating = false
        passwordFillState.isAwaitingHostResult = true
        schedulePasswordFillTimeout(for: challenge.requestID, sessionToken: token)
        return approval ?? Self.passwordFillRefusal(of: challenge, outcome: .unavailable)
    }

    private static func passwordFillRefusal(
        of challenge: PasswordFillChallengePayload,
        outcome: BiometricUnlockClientOutcome
    ) -> PasswordFillApprovalPayload? {
        try? PasswordFillApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: outcome
        )
    }

    private func handleIncomingPasswordFillResult(_ result: PasswordFillResultPayload, token: UUID) {
        guard activeSessionToken == token else {
            return
        }
        if let activeID = passwordFillState.activeRequestID,
           activeID != result.requestID,
           result.status != .filled {
            return
        }
        if passwordFillState.activeRequestID == result.requestID || passwordFillState.activeRequestID == nil {
            cancelPendingPasswordFillFlow(clearNotice: false)
        }
        passwordFillState.noticeMessage = Self.passwordFillNotice(for: result.status)
        passwordFillState.isFailureNotice = result.status != .filled
    }

    func cancelPendingPasswordFillFlow(clearNotice: Bool) {
        passwordFillRuntime.promptTask?.cancel()
        passwordFillRuntime.promptTask = nil
        passwordFillRuntime.timeoutTask?.cancel()
        passwordFillRuntime.timeoutTask = nil
        let wasAuthenticating = passwordFillState.isAuthenticating
        let promptToken = passwordFillRuntime.externalPromptToken
        if wasAuthenticating {
            passwordFillRuntime.externalPromptToken = nil
        }
        passwordFillState.activeRequestID = nil
        passwordFillState.activeRequestSessionToken = nil
        passwordFillState.activeTarget = nil
        passwordFillState.isAwaitingChallenge = false
        passwordFillState.isAuthenticating = false
        passwordFillState.isAwaitingHostResult = false
        if wasAuthenticating {
            endBiometricPrompt(promptToken, ownerApproved: false)
        }
        if clearNotice {
            passwordFillState.noticeMessage = nil
            passwordFillState.isFailureNotice = false
        }
    }

    private func schedulePasswordFillTimeout(for requestID: UUID, sessionToken: UUID?) {
        passwordFillRuntime.timeoutTask?.cancel()
        let timeout = Duration.seconds(Int64(PasswordFillChallengePayload.challengeTTLSeconds))
        passwordFillRuntime.timeoutTask = Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self,
                  !Task.isCancelled,
                  self.passwordFillState.activeRequestID == requestID,
                  self.passwordFillState.activeRequestSessionToken == sessionToken,
                  self.passwordFillState.isAwaitingChallenge || self.passwordFillState.isAwaitingHostResult
            else {
                return
            }
            self.cancelPendingPasswordFillFlow(clearNotice: false)
            self.passwordFillState.noticeMessage = Self.passwordFillNotice(for: .refusedExpiredOrReplay)
            self.passwordFillState.isFailureNotice = true
        }
    }

    func awaitPendingPasswordFillTaskForTesting() async {
        await passwordFillRuntime.promptTask?.value
    }

    func resetPasswordFillStateForSessionEnd() {
        cancelPendingPasswordFillFlow(clearNotice: true)
        passwordFillState.hostState = nil
    }

    static let pairMacAgainForPasswordFillNotice: LocalizedStringResource = """
    Pair this Mac again to fill Mac passwords from this device. \
    This is necessary after a change to Face ID or Touch ID.
    """

    static func passwordFillNotice(for status: PasswordFillStatus) -> LocalizedStringResource {
        switch status {
        case .filled:
            "Mac password filled."
        case .refusedNotOptedIn:
            "Turn on Fill Mac Password Prompts in Vetro for Mac Settings."
        case .refusedNotReady:
            "No password prompt is ready on this Mac."
        case .refusedTargetChanged:
            "The password prompt changed before filling. Try again."
        case .refusedViewOnly:
            ControlRefusal.text
        case .refusedAccessibilityDenied:
            "The Mac does not let Vetro control it. Open Vetro on the Mac and allow control of all apps."
        case .refusedExpiredOrReplay:
            "Password fill request expired. Try again."
        case .refusedRateLimited:
            "Too many password fill attempts. Wait a minute and try again."
        case .refusedBiometryFailed:
            "Password fill was not approved. Try again."
        case .failedKeychainUnavailable:
            "The Mac cannot open its saved password. Enter it on the Mac or type it."
        case .failedInjection:
            "Vetro could not fill the password. Try typing it instead."
        }
    }
}
