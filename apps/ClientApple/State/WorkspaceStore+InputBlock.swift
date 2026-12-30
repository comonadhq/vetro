import CoreProtocol
import SwiftUI

extension WorkspaceStore {
    var isEffectiveInputEnabled: Bool {
        isInputPermitted && !faceIDLockController.shouldBlockVideoFrames
    }

    var isInputPermitted: Bool {
        guard connectionState.isHostInputEnabled, planAccess == .open else {
            return false
        }
        guard let activeHostKey = activeConnectedHostPublicKeyHex else {
            return true
        }
        return pairedHosts.contains { $0.publicKeyHex == activeHostKey }
    }

    var inputBlockReason: InputBlockReason? {
        guard connectionState.isConnected else {
            return nil
        }
        if macUnlockState.hostLockState?.isScreenLocked == true {
            return .screenLocked
        }
        return screenState.reportedBlock ?? (connectionState.isHostInputEnabled ? nil : .viewOnly)
    }

    var blockOfThePointer: InputBlockReason? {
        switch inputBlockReason {
        case .accessibilityMissing where connectionState.isHostInputEnabled: nil
        case let reason: reason
        }
    }

    var blockOfTheWholeMac: InputBlockReason? {
        blockOfThePointer == .passwordField ? nil : blockOfThePointer
    }

    var visibleInputBlock: InputBlockReason? {
        screenState.isBlockNoticeVisible && !faceIDLockController.shouldBlockVideoFrames ? inputBlockReason : nil
    }

    var lockedMacStep: LockedMacStep {
        guard isEffectiveInputEnabled,
              negotiatedProtocolFeatures?.contains(.biometricLockScreenUnlock) == true,
              let lockState = macUnlockState.hostLockState
        else {
            return .unlockAtTheMac
        }
        guard macUnlockAuthenticator.isSupportedDevice else {
            return .needsIPhone
        }
        if canOfferBiometricMacUnlock {
            return .unlockHere
        }
        return lockState.isRemoteUnlockEnabled ? .finishRemoteUnlock : .turnOnRemoteUnlock
    }

    func nextStep(for reason: InputBlockReason) -> LocalizedStringResource {
        reason.nextStep(lockedMac: lockedMacStep)
    }

    func handleIncomingInputBlock(_ reason: InputBlockReason?) {
        let question = sessionQuestion
        let wasStopped = blockOfThePointer != nil
        screenState.reportedBlock = reason
        if reason == .passwordField { showInputBlockNotice() }
        updateMacHandoff(after: question)
        if hidesWindowNames { windowIcons.pending = nil }
        screenState.fieldLeave.blockChanged(to: reason)
        if wasStopped || blockOfThePointer != nil {
            liftDeviceTouches()
        }
        if reason != nil {
            screenState.blockCount += 1
            discardLaterSteps()
            voiceRemote.stopForBoundary()
        }
        if blockOfThePointer != nil {
            dropLockedItem()
        }
        if reason == .sharingStopped {
            displayFocusState.surfaceNoticeBanner = nil
        }
        endCoveredGuideCard()
    }

    func keepsStopReason(for outcome: SurfaceOutcome) -> Bool {
        inputBlockReason == .sharingStopped && (outcome.rejection != nil || outcome.surfaceRevision == 0)
    }

    func showMacLock() async {
        showInputBlockNotice()
        try? await Task.sleep(for: firstScreen.windowsPause)
        guard connectionState.isConnected, inputBlockReason == nil else {
            return
        }
        let isKnown = negotiatedProtocolFeatures?.contains(.biometricLockScreenUnlock) == true
        macUnlockState.isFailureNotice = !isKnown
        macUnlockState.noticeMessage = isKnown
            ? "The Mac is not locked. You can use it now."
            : LocalizedStringResource(stringLiteral: FunctionBlock.olderMacApp.text)
    }

    func showInputBlockNotice() {
        guard inputBlockReason != nil, !screenState.isBlockNoticeVisible else {
            return
        }
        screenState.isBlockNoticeVisible = true
        screenState.fieldLeave.rest.start()
    }

    func dismissInputBlockNotice() {
        screenState.isBlockNoticeVisible = false
        screenState.fieldLeave.forgetTheEnd()
    }

    var visibleMacPrompt: MacPrompt? {
        guard screenState.isMacPromptNoticeVisible, connectionState.isConnected,
              !faceIDLockController.shouldBlockVideoFrames
        else {
            return nil
        }
        return screenState.macPrompt
    }

    func handleIncomingMacPrompt(_ prompt: MacPrompt?) {
        let question = sessionQuestion
        screenState.macPrompt = prompt
        screenState.isMacPromptNoticeVisible = prompt != nil
        screenState.macPromptCount += prompt == nil ? 0 : 1
        updateMacHandoff(after: question)
    }

    var needsActionOnMac: Bool {
        inputBlockReason == .passwordField || screenState.macPrompt?.needsLocalAnswer == true
    }

    func resetMacHandoff() {
        screenState.handoff = MacHandoff()
        screenState.reportedBlock = nil
        screenState.macPrompt = nil
        screenState.isMacPromptNoticeVisible = false
        screenState.isBlockNoticeVisible = false
        screenState.fieldLeave.endSession()
    }

    private func updateMacHandoff(after question: UUID?) {
        let block = inputBlockReason
        let prompt = screenState.macPrompt
        let previous = screenState.handoff.id
        guard let event = screenState.handoff.update(block: block, prompt: prompt) else {
            updateSessionNotice(after: question)
            return
        }
        history.record(event, reference: screenState.handoff.id ?? previous)
        if event == .needsMac {
            productivity.clipboardHandoffGeneration &+= 1
            pauseJobForMac()
            if productivity.isClipboardImageOnItsWay {
                clearClipboardPush()
                Task { await cancelFileSender() }
            }
            if block != .passwordField {
                screenState.blockCount += 1
                discardLaterSteps()
            }
            finishPhoneText()
        } else if jobs.isPanelOpen {
            jobPanelAppeared()
        }
        updateSessionNotice(after: question)
    }

    func dismissMacPromptNotice() {
        screenState.isMacPromptNoticeVisible = false
    }
}
