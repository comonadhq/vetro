import CoreProtocol
import Foundation

struct ClientMacUnlockRuntime {
    var promptTask: Task<Void, Never>?
    var timeoutTask: Task<Void, Never>?
    var externalPromptToken: UUID?
}

struct ClientMacUnlockState: Equatable, Sendable {
    var hostLockState: HostLockStatePayload?
    var activeRequestID: UUID?
    var activeRequestSessionToken: UUID?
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
    var canOfferBiometricMacUnlock: Bool {
        connectionState.isConnected
            && isEffectiveInputEnabled
            && !faceIDLockController.shouldBlockVideoFrames
            && macUnlockAuthenticator.isSupportedDevice
            && negotiatedProtocolFeatures?.contains(.biometricLockScreenUnlock) == true
            && macUnlockState.hostLockState?.isScreenLocked == true
            && isMacUnlockReady
    }

    var isMacUnlockReady: Bool {
        macUnlockState.hostLockState?.isRemoteUnlockEnabled == true
            && macUnlockState.hostLockState?.isRemoteUnlockConfigured == true
    }

    func dismissMacUnlockNotice() {
        macUnlockState.noticeMessage = nil
        macUnlockState.isFailureNotice = false
    }

    @discardableResult
    func requestBiometricMacUnlock() async -> UUID? {
        guard canOfferBiometricMacUnlock,
              !macUnlockState.isInProgress,
              !passwordFillState.isInProgress,
              !isApprovalPromptOpen, !isCheckingWindowButton,
              isSceneActive
        else {
            return nil
        }
        if let refusal = biometricStateRefusal {
            macUnlockState.noticeMessage = refusal
            macUnlockState.isFailureNotice = true
            return nil
        }
        let requestID = UUID()
        macUnlockState.activeRequestID = requestID
        macUnlockState.activeRequestSessionToken = activeSessionToken
        macUnlockState.isAwaitingChallenge = true
        macUnlockState.isAuthenticating = false
        macUnlockState.isAwaitingHostResult = false
        macUnlockState.noticeMessage = nil
        macUnlockState.isFailureNotice = false
        scheduleMacUnlockTimeout(for: requestID, sessionToken: activeSessionToken)
        await sendControlMessage(.requestUnlockChallenge(requestID: requestID))
        return requestID
    }

    private var biometricStateRefusal: LocalizedStringResource? {
        guard case let .refused(state) = biometricDecisionForMacAction else {
            return nil
        }
        return Self.macUnlockRefusalNotice(for: state, unavailable: faceIDLockController.biometryProblem)
    }

    private static func macUnlockRefusalNotice(
        for state: PairingBiometrics,
        unavailable: LocalizedStringResource
    ) -> LocalizedStringResource? {
        switch state {
        case .same, .needsTokenVerification: nil
        case .unavailable: unavailable
        case .changed, .neverSaved: pairMacAgainNotice
        }
    }

    func handleIncomingHostLockState(_ state: HostLockStatePayload, token: UUID) {
        guard activeSessionToken == token else {
            return
        }
        let wasLocked = macUnlockState.hostLockState?.isScreenLocked == true
        macUnlockState.hostLockState = state
        if state.isScreenLocked {
            cancelWindowCheck()
            cancelPendingPasswordFillFlow(clearNotice: false)
            clearPendingBiometricReconfirm(clearNotice: false)
            closeManualPasswordInput()
            windowIcons.pending = nil
            let previous = sessionQuestion
            screenState.handoff = MacHandoff()
            screenState.macPrompt = nil
            screenState.passwordPromptNoticeID = nil
            updateSessionNotice(after: previous)
        }
        if wasLocked, !state.isScreenLocked, productivity.isPowerActionDone {
            clearPowerActionNotice()
        }
        if let activeHex = activeConnectedHostPublicKeyHex {
            recordWidgetHostPowerState(
                forHostPublicKeyHex: activeHex,
                powerState: state.isScreenLocked ? .locked : .awake
            )
        }
        let preserveReconfirmNotice = macUnlockState.noticeMessage?.key == Self.pairMacAgainNotice.key
            && canOfferBiometricReconfirm
        if (wasLocked && !state.isScreenLocked && macUnlockState.isFailureNotice && !preserveReconfirmNotice)
            || (!wasLocked && state.isScreenLocked && macUnlockState.noticeMessage != nil) {
            macUnlockState.noticeMessage = nil
            macUnlockState.isFailureNotice = false
        }
        if !state.isScreenLocked || !state.isRemoteUnlockEnabled || !state.isRemoteUnlockConfigured {
            cancelPendingMacUnlockFlow(clearNotice: false)
        }
        endCoveredGuideCard()
    }

    func handleIncomingUnlockChallenge(_ challenge: UnlockChallengePayload, token: UUID) async {
        guard activeSessionToken == token,
              macUnlockState.activeRequestSessionToken == token,
              macUnlockState.activeRequestID == challenge.requestID,
              macUnlockState.isAwaitingChallenge
        else {
            return
        }
        guard canOfferBiometricMacUnlock, isSceneActive else {
            cancelPendingMacUnlockFlow(clearNotice: false)
            if let cancelled = Self.refusal(of: challenge, outcome: .cancelled) {
                await sendControlMessage(.submitUnlockApproval(cancelled))
            }
            return
        }
        switch biometricDecisionForMacAction {
        case .proceedWithoutPrompt:
            await submitTrustedUnlockApproval(challenge, token: token)
            return
        case let .refused(state):
            cancelPendingMacUnlockFlow(clearNotice: false)
            macUnlockState.noticeMessage = Self.macUnlockRefusalNotice(
                for: state,
                unavailable: faceIDLockController.biometryProblem
            )
            macUnlockState.isFailureNotice = true
            if let cancelled = Self.refusal(of: challenge, outcome: .cancelled) {
                await sendControlMessage(.submitUnlockApproval(cancelled))
            }
            return
        case .requireFreshPrompt:
            break
        }
        let startLockGeneration = faceIDLockController.lockGeneration
        let (hostName, hostPublicKeyHex) = (macDisplayName, activeConnectedHostPublicKeyHex)
        let binding = activePairingBiometricBinding
        macUnlockRuntime.timeoutTask?.cancel()
        macUnlockRuntime.timeoutTask = nil
        (macUnlockState.isAwaitingChallenge, macUnlockState.isAuthenticating) = (false, true)
        let promptToken = faceIDLockController.beginExternalBiometricPrompt()
        macUnlockRuntime.promptTask?.cancel()
        macUnlockRuntime.externalPromptToken = promptToken
        let request = MacUnlockPromptRequest(
            challenge: challenge,
            hostName: hostName,
            hostPublicKeyHex: hostPublicKeyHex,
            binding: binding,
            token: token,
            startLockGeneration: startLockGeneration,
            promptToken: promptToken
        )
        macUnlockRuntime.promptTask = Task<Void, Never> { @MainActor [weak self] in
            await self?.runBiometricMacUnlockPrompt(request)
        }
    }

    private struct MacUnlockPromptRequest {
        let challenge: UnlockChallengePayload
        let hostName: String
        let hostPublicKeyHex: String?
        let binding: PairingBiometricBinding
        let token: UUID
        let startLockGeneration: UInt64
        let promptToken: UUID?
    }

    private func runBiometricMacUnlockPrompt(_ request: MacUnlockPromptRequest) async {
        let result = await macUnlockAuthenticator.buildApproval(
            for: request.challenge,
            hostName: request.hostName,
            hostPublicKeyHex: request.hostPublicKeyHex,
            binding: request.binding
        )
        if result.outcome == .authenticated {
            await refreshVerifiedBiometricStateHashIfNeeded(forHostPublicKeyHex: request.hostPublicKeyHex)
        }
        let answer = answerMacUnlockChallenge(
            request.challenge,
            approval: result.payload,
            token: request.token,
            startLockGeneration: request.startLockGeneration
        )
        endBiometricPrompt(request.promptToken, ownerApproved: answer?.biometricOutcome == .authenticated)
        if macUnlockRuntime.externalPromptToken == request.promptToken {
            macUnlockRuntime.externalPromptToken = nil
        }
        if result.outcome == .biometricsChanged, activeSessionToken == request.token {
            cancelPendingMacUnlockFlow(clearNotice: false)
            macUnlockState.noticeMessage = Self.pairMacAgainNotice
            macUnlockState.isFailureNotice = true
        }
        if let answer {
            await sendControlMessage(.submitUnlockApproval(answer), while: { [weak self] in
                answer.biometricOutcome != .authenticated
                    || self?.macUnlockState.activeRequestID == answer.requestID
            })
        }
    }

    private func submitTrustedUnlockApproval(
        _ challenge: UnlockChallengePayload,
        token: UUID
    ) async {
        macUnlockRuntime.timeoutTask?.cancel()
        macUnlockRuntime.timeoutTask = nil
        macUnlockState.isAwaitingChallenge = false
        macUnlockState.isAuthenticating = false
        macUnlockState.isAwaitingHostResult = true
        scheduleMacUnlockTimeout(for: challenge.requestID, sessionToken: token)
        if let approval = try? UnlockApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .authenticated
        ) {
            await sendControlMessage(.submitUnlockApproval(approval), while: { [weak self] in
                self?.pairingBiometrics == .same && self?.macUnlockState.activeRequestID == approval.requestID
            })
        }
    }

    private func answerMacUnlockChallenge(
        _ challenge: UnlockChallengePayload,
        approval: UnlockApprovalPayload?,
        token: UUID,
        startLockGeneration: UInt64
    ) -> UnlockApprovalPayload? {
        let matchesActiveRequest = macUnlockState.activeRequestSessionToken == token
            && macUnlockState.activeRequestID == challenge.requestID
        let stillValid = activeSessionToken == token
            && matchesActiveRequest
            && canOfferBiometricMacUnlock
            && pairingBiometrics == .same
            && faceIDLockController.lockGeneration == startLockGeneration
            && !Task.isCancelled

        guard stillValid else {
            let replacedByAnotherRequest = macUnlockState.activeRequestID != nil && !matchesActiveRequest
            if matchesActiveRequest {
                cancelPendingMacUnlockFlow(clearNotice: false)
            }
            guard activeSessionToken == token, !replacedByAnotherRequest else {
                return nil
            }
            return Self.refusal(of: challenge, outcome: .cancelled)
        }
        macUnlockState.isAuthenticating = false
        macUnlockState.isAwaitingHostResult = true
        scheduleMacUnlockTimeout(for: challenge.requestID, sessionToken: token)
        return approval ?? Self.refusal(of: challenge, outcome: .unavailable)
    }

    private static func refusal(
        of challenge: UnlockChallengePayload,
        outcome: BiometricUnlockClientOutcome
    ) -> UnlockApprovalPayload? {
        try? UnlockApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: outcome
        )
    }

    func handleIncomingUnlockResult(_ result: UnlockResultPayload, token: UUID) async {
        guard activeSessionToken == token else {
            return
        }
        if let activeID = macUnlockState.activeRequestID,
           activeID != result.requestID,
           result.status != .unlocked {
            return
        }
        if macUnlockState.activeRequestID == nil,
           macUnlockState.hostLockState?.isScreenLocked == false,
           result.status != .unlocked {
            return
        }
        if macUnlockState.activeRequestID == result.requestID || macUnlockState.activeRequestID == nil {
            cancelPendingMacUnlockFlow(clearNotice: false)
        }
        if result.status == .unlocked {
            if productivity.isPowerActionDone {
                clearPowerActionNotice()
            }
            if let existing = macUnlockState.hostLockState {
                macUnlockState.hostLockState = HostLockStatePayload(
                    isScreenLocked: false,
                    isRemoteUnlockEnabled: existing.isRemoteUnlockEnabled,
                    isRemoteUnlockConfigured: existing.isRemoteUnlockConfigured
                )
            }
            if let activeHex = activeConnectedHostPublicKeyHex {
                recordWidgetHostPowerState(forHostPublicKeyHex: activeHex, powerState: .awake)
            }
            await sendControlMessage(.requestKeyframe)
        }
        macUnlockState.noticeMessage = Self.macUnlockNotice(for: result.status)
        macUnlockState.isFailureNotice = result.status != .unlocked
    }

    func cancelPendingMacUnlockFlow(clearNotice: Bool) {
        macUnlockRuntime.promptTask?.cancel()
        macUnlockRuntime.promptTask = nil
        macUnlockRuntime.timeoutTask?.cancel()
        macUnlockRuntime.timeoutTask = nil
        let wasAuthenticating = macUnlockState.isAuthenticating
        let promptToken = macUnlockRuntime.externalPromptToken
        if wasAuthenticating {
            macUnlockRuntime.externalPromptToken = nil
        }
        macUnlockState.activeRequestID = nil
        macUnlockState.activeRequestSessionToken = nil
        macUnlockState.isAwaitingChallenge = false
        macUnlockState.isAuthenticating = false
        macUnlockState.isAwaitingHostResult = false
        if wasAuthenticating {
            endBiometricPrompt(promptToken, ownerApproved: false)
        }
        if clearNotice {
            macUnlockState.noticeMessage = nil
            macUnlockState.isFailureNotice = false
        }
    }

    private func scheduleMacUnlockTimeout(for requestID: UUID, sessionToken: UUID?) {
        macUnlockRuntime.timeoutTask?.cancel()
        let timeout = Duration.seconds(Int64(UnlockChallengePayload.challengeTTLSeconds))
        macUnlockRuntime.timeoutTask = Task<Void, Never> { @MainActor [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self,
                  !Task.isCancelled,
                  self.macUnlockState.activeRequestID == requestID,
                  self.macUnlockState.activeRequestSessionToken == sessionToken,
                  self.macUnlockState.isAwaitingChallenge || self.macUnlockState.isAwaitingHostResult
            else {
                return
            }
            self.cancelPendingMacUnlockFlow(clearNotice: false)
            self.macUnlockState.noticeMessage = Self.macUnlockNotice(for: .refusedExpiredOrReplay)
            self.macUnlockState.isFailureNotice = true
        }
    }

    func awaitPendingMacUnlockTaskForTesting() async {
        await macUnlockRuntime.promptTask?.value
    }

    func resetMacUnlockStateForSessionEnd() {
        cancelPendingMacUnlockFlow(clearNotice: true)
        macUnlockState.hostLockState = nil
    }

    static let pairMacAgainNotice: LocalizedStringResource =
        "Pair this Mac again to unlock it from this iPhone. This is necessary after a change to Face ID or Touch ID."

    static func macUnlockNotice(for status: UnlockActionStatus) -> LocalizedStringResource {
        switch status {
        case .unlocked:
            "Mac unlocked."
        case .refusedNotOptedIn:
            "This Mac does not let your phone unlock it. Turn on Unlock With iPhone in Vetro for Mac."
        case .refusedNotLocked:
            "This Mac is already unlocked."
        case .refusedViewOnly:
            ControlRefusal.text
        case .refusedAccessibilityDenied:
            "The Mac does not let Vetro control it. Open Vetro on the Mac and allow control of all apps."
        case .refusedExpiredOrReplay:
            "Unlock request expired. Try again."
        case .refusedRateLimited:
            "Too many unlock attempts. Wait a minute and try again."
        case .refusedBiometryFailed:
            "The unlock was not approved. Try again."
        case .failedKeychainUnavailable:
            "The Mac cannot open its saved password. Unlock it on the Mac."
        case .failedUnlockDidNotClear:
            "Mac did not unlock. Check the saved password in Vetro for Mac Settings."
        }
    }
}
