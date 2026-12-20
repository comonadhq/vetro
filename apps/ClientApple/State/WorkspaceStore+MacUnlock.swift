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
            && macUnlockState.hostLockState?.isRemoteUnlockEnabled == true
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
        guard macUnlockAuthenticator.isSupportedDevice,
              isSceneActive,
              !faceIDLockController.shouldBlockVideoFrames
        else {
            cancelPendingMacUnlockFlow(clearNotice: false)
            if let cancelled = try? UnlockApprovalPayload(
                requestID: challenge.requestID,
                challengeID: challenge.challengeID,
                nonce: challenge.nonce,
                biometricOutcome: .cancelled
            ) {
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
            defer {
                if self.macUnlockRuntime.externalPromptToken == promptToken {
                    self.macUnlockRuntime.externalPromptToken = nil
                }
                self.faceIDLockController.endExternalBiometricPrompt(promptToken)
            }
            let approval = await self.macUnlockAuthenticator.buildApproval(for: challenge, hostName: hostName)
            await self.finishMacUnlockBiometricPrompt(
                approval: approval,
                challenge: challenge,
                token: token,
                startLockGeneration: startLockGeneration
            )
        }
    }

    private func finishMacUnlockBiometricPrompt(
        approval: UnlockApprovalPayload?,
        challenge: UnlockChallengePayload,
        token: UUID,
        startLockGeneration: UInt64
    ) async {
        let matchesActiveRequest = macUnlockState.activeRequestSessionToken == token
            && macUnlockState.activeRequestID == challenge.requestID
        let stillValid = activeSessionToken == token
            && matchesActiveRequest
            && !faceIDLockController.shouldBlockVideoFrames
            && faceIDLockController.lockGeneration == startLockGeneration
            && !Task.isCancelled

        guard stillValid else {
            let replacedByAnotherRequest = macUnlockState.activeRequestID != nil && !matchesActiveRequest
            if matchesActiveRequest {
                cancelPendingMacUnlockFlow(clearNotice: false)
            }
            if activeSessionToken == token,
               !replacedByAnotherRequest,
               let cancelled = try? UnlockApprovalPayload(
                   requestID: challenge.requestID,
                   challengeID: challenge.challengeID,
                   nonce: challenge.nonce,
                   biometricOutcome: .cancelled
               ) {
                await sendControlMessage(.submitUnlockApproval(cancelled))
            }
            return
        }

        let outboundApproval = approval ?? (try? UnlockApprovalPayload(
            requestID: challenge.requestID,
            challengeID: challenge.challengeID,
            nonce: challenge.nonce,
            biometricOutcome: .unavailable
        ))
        guard let outboundApproval else {
            cancelPendingMacUnlockFlow(clearNotice: false)
            return
        }
        macUnlockState.isAuthenticating = false
        macUnlockState.isAwaitingHostResult = true
        scheduleMacUnlockTimeout(for: challenge.requestID, sessionToken: token)
        await sendControlMessage(.submitUnlockApproval(outboundApproval))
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
        if let promptToken = macUnlockRuntime.externalPromptToken {
            macUnlockRuntime.externalPromptToken = nil
            faceIDLockController.endExternalBiometricPrompt(promptToken)
        }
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

    static func macUnlockNotice(for status: UnlockActionStatus) -> LocalizedStringResource {
        switch status {
        case .unlocked:
            "Mac unlocked."
        case .refusedNotOptedIn:
            "Turn on Remote Unlock in Vetro for Mac Settings first."
        case .refusedNotLocked:
            "This Mac is already unlocked."
        case .refusedViewOnly:
            "Turn off View-Only on your Mac to unlock it remotely."
        case .refusedAccessibilityDenied:
            "Allow Accessibility in macOS Privacy & Security to unlock remotely."
        case .refusedExpiredOrReplay:
            "Unlock request expired. Try again."
        case .refusedRateLimited:
            "Too many unlock attempts. Wait a minute and try again."
        case .refusedBiometryFailed:
            "Biometric approval was not completed."
        case .failedKeychainUnavailable:
            "Your Mac Keychain is locked. Unlock your Mac directly."
        case .failedUnlockDidNotClear:
            "Mac did not unlock. Check the saved password in Vetro for Mac Settings."
        }
    }
}
