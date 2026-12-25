import CoreProtocol
import Foundation

struct ClientMacUnlockRuntime {
    var promptTask: Task<Void, Never>?
    var timeoutTask: Task<Void, Never>?
    var externalPromptToken: UUID?
}

enum MacUnlockBannerPresentation: Equatable, Sendable {
    case none
    case notice(message: LocalizedStringResource, isFailure: Bool)
    case prompt
}

struct ClientMacUnlockState: Equatable, Sendable {
    var hostLockState: HostLockStatePayload?
    var activeRequestID: UUID?
    var activeRequestSessionToken: UUID?
    var isAwaitingChallenge = false
    var isAuthenticating = false
    var isAwaitingHostResult = false
    var noticeMessage: LocalizedStringResource?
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

    var macUnlockBannerPresentation: MacUnlockBannerPresentation {
        guard connectionState.isConnected, !faceIDLockController.shouldBlockVideoFrames else {
            return .none
        }
        if let notice = macUnlockState.noticeMessage {
            return .notice(message: notice, isFailure: macUnlockState.isFailureNotice)
        }
        if canOfferBiometricMacUnlock {
            return .prompt
        }
        return .none
    }

    func dismissMacUnlockNotice() {
        macUnlockState.noticeMessage = nil
        macUnlockState.isFailureNotice = false
    }

    @discardableResult
    func requestBiometricMacUnlock() async -> UUID? {
        guard canOfferBiometricMacUnlock,
              !macUnlockState.isInProgress,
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
        let paired = pairedHosts.first { $0.publicKeyHex == activeConnectedHostPublicKeyHex }?.biometricState
        return switch (paired, macUnlockAuthenticator.biometricState()) {
        case let (paired?, current?) where paired == current: nil
        case (.some, nil): faceIDLockController.biometryProblem
        default: Self.pairMacAgainNotice
        }
    }

    func handleIncomingHostLockState(_ state: HostLockStatePayload, token: UUID) {
        guard activeSessionToken == token else {
            return
        }
        let wasLocked = macUnlockState.hostLockState?.isScreenLocked == true
        macUnlockState.hostLockState = state
        if let activeHex = activeConnectedHostPublicKeyHex {
            recordWidgetHostPowerState(
                forHostPublicKeyHex: activeHex,
                powerState: state.isScreenLocked ? .locked : .awake
            )
        }
        if (wasLocked && !state.isScreenLocked && macUnlockState.isFailureNotice)
            || (!wasLocked && state.isScreenLocked && macUnlockState.noticeMessage != nil) {
            macUnlockState.noticeMessage = nil
            macUnlockState.isFailureNotice = false
        }
        if !state.isScreenLocked || !state.isRemoteUnlockEnabled || !state.isRemoteUnlockConfigured {
            cancelPendingMacUnlockFlow(clearNotice: false)
        }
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
        let startLockGeneration = faceIDLockController.lockGeneration
        let hostName = connectedMacDisplayName
        macUnlockRuntime.timeoutTask?.cancel()
        macUnlockRuntime.timeoutTask = nil
        macUnlockState.isAwaitingChallenge = false
        macUnlockState.isAuthenticating = true
        let promptToken = faceIDLockController.beginExternalBiometricPrompt()
        macUnlockRuntime.promptTask?.cancel()
        macUnlockRuntime.externalPromptToken = promptToken
        macUnlockRuntime.promptTask = Task<Void, Never> { @MainActor [weak self] in
            guard let self else {
                return
            }
            let approval = await self.macUnlockAuthenticator.buildApproval(for: challenge, hostName: hostName)
            let answer = self.answerMacUnlockChallenge(
                challenge,
                approval: approval,
                token: token,
                startLockGeneration: startLockGeneration
            )
            self.endMacUnlockPrompt(promptToken, ownerApproved: approval?.biometricOutcome == .authenticated)
            if let answer {
                await self.sendControlMessage(.submitUnlockApproval(answer), while: { [weak self] in
                    answer.biometricOutcome != .authenticated
                        || self?.macUnlockState.activeRequestID == answer.requestID
                })
            }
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
        endMacUnlockPrompt(macUnlockRuntime.externalPromptToken, ownerApproved: false)
        macUnlockState.activeRequestID = nil
        macUnlockState.activeRequestSessionToken = nil
        macUnlockState.isAwaitingChallenge = false
        macUnlockState.isAuthenticating = false
        macUnlockState.isAwaitingHostResult = false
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

    private var connectedMacDisplayName: String {
        if case let .connected(hostName, _, _) = connectionState {
            return hostName
        }
        return "Mac"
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
            "The Mac does not let Vetro control it. Open Vetro on the Mac and allow Accessibility."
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
