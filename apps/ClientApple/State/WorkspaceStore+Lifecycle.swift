import Foundation
import SwiftUI
import UIKit

extension WorkspaceStore {
    @discardableResult
    func applyScenePhaseChangeSynchronously(
        _ phase: ScenePhase,
        targetWindows: [UIWindow]? = nil
    ) -> Task<Void, Never>? {
        if phase != .inactive {
            sceneChangedForMicrophone(isInBackground: phase == .background)
        }
        switch phase {
        case .active:
            return applySceneDidBecomeActive()
        case .inactive:
            return applyDeactivationPrivacy(didEnterBackground: false, targetWindows: targetWindows)
        case .background:
            enqueueTailnetPolicy(presence: .background)
            return applyDeactivationPrivacy(didEnterBackground: true, targetWindows: targetWindows)
        @unknown default:
            return applyDeactivationPrivacy(didEnterBackground: false, targetWindows: targetWindows)
        }
    }

    private func applySceneDidBecomeActive() -> Task<Void, Never>? {
        enqueueTailnetPolicy(presence: .foreground)
        isSceneActive = true
        nearby.sceneChanged(isActive: true)
        if let alertDelivery { Task { await alertDelivery.resume() } }
        clearLeftOpenMac()
        let wasLocked = faceIDLockController.isLocked
        if faceIDLockController.handleSceneDidBecomeActive() {
            grantTrustForAMatch()
        } else if faceIDLockController.isLocked, !wasLocked {
            endVisit()
            hideSessionForLock(in: nil)
            privacyCoverCoordinator.closePagesAtOnce()
        }
        reconcileSurfaceLaunchLifecycle(didEnterBackground: false)
        let requiresSubscriptionCheck = entitlementAdapter.entitlementMode.requiresSubscriptionCheck
        if !faceIDLockController.shouldBlockVideoFrames {
            startWaitingFirstDial()
            performPendingAlertActionIfReady()
            let audioTask = syncAudioLifecycleSynchronously()
            let focusTask: Task<Void, Never>?
            clearCovers()
            firstScreen.sample?.follow(.active)
            if connectionState.isConnected {
                videoRenderer.handleSceneDidBecomeActive()
                focusTask = enqueueReconcileWorkspaceFocus(pauseReason: .sceneInactive)
            } else {
                focusTask = nil
            }
            return Task { @MainActor [weak self] in
                await focusTask?.value
                await audioTask?.value
                await self?.askAgainForWantedWindow()
                if requiresSubscriptionCheck {
                    await self?.refreshEntitlement()
                }
            }
        }
        let audioTask = syncAudioLifecycleSynchronously()
        return Task { @MainActor [weak self] in
            await audioTask?.value
            await Task.yield()
            guard let self else {
                return
            }
            if self.isSceneActive {
                self.privacyCoverCoordinator.removeCovers()
            }
            if requiresSubscriptionCheck {
                await self.refreshEntitlement()
            }
        }
    }

    var keepsLiveScreenDuringTransientInactive: Bool {
        let hasActivePhonePasswordOverlay = isPasswordInputActive
            && !screenState.hasHardwareKeyboard
            && !isModalPresented
            && !displayFocusState.isDisplayFocusSheetPresented
            && tailnetSignInSheet == nil
            && !isAnswerPanelOpen
            && phoneTyping.passwordInput?.isFirstResponder == true
        return hasActivePhonePasswordOverlay || isQuestionOpen
    }

    private var isQuestionOpen: Bool {
        guard !faceIDLockController.isLocked else {
            return false
        }
        return passwordFillState.isAuthenticating
            || macUnlockState.isAuthenticating
            || isApprovalPromptOpen
            || ask.isCheckingPerson
            || isCheckingWindowButton
            || faceIDLockController.isConfirmingPerson
            || payment.isAtTheStore
            || alerts.isAsking
            || shownStore.isMicrophoneQuestionOpen
            || nearby.isQuestionOpen
            || (pairingEntry != nil && firstScreen.isCameraQuestionDue())
    }

    private func applyDeactivationPrivacy(
        didEnterBackground: Bool,
        targetWindows: [UIWindow]?
    ) -> Task<Void, Never>? {
        nearby.sceneChanged(isActive: false)
        let preservesLiveOverlay = !didEnterBackground && keepsLiveScreenDuringTransientInactive
        rememberOpenMac()
        finishPhoneText()
        if !preservesLiveOverlay {
            phoneTyping.passwordInput?.clearAndForget()
        }
        if didEnterBackground || !isAskingForMicrophone {
            voiceRemote.closeMicrophone(saying: DictationCancellationReason.backgrounded.sentence)
            #if VETRO_WORD_LINE
                lentMicrophone.leftApp()
            #endif
        }
        faceIDLockController.handleSceneWillDeactivateOrBackground(
            isBackground: didEnterBackground,
            isQuestionOpen: isQuestionOpen
        )
        var reconfirmCancelTask: Task<Void, Never>?
        if didEnterBackground {
            reconfirmCancelTask = endVisit()
            saveLeftOpenMac()
            if pendingHostUpdateReconnect != nil || (failoverStatus.isReconnecting && !returnsToAVisit) {
                stopReconnecting()
            } else if failoverStatus == .exhausted {
                cancelFailover()
            }
        }
        if didEnterBackground, faceIDLockController.isLocked {
            hideSessionForLock(in: targetWindows)
        } else if preservesLiveOverlay {
            watchSharpScreen()
        } else {
            coverMacs(in: targetWindows)
        }
        if didEnterBackground { forgetHeldPicture() }
        isSceneActive = false
        firstScreen.sample?.follow(didEnterBackground ? .background : .inactive)
        reconcileSurfaceLaunchLifecycle(didEnterBackground: didEnterBackground)
        let audioTask = syncAudioLifecycleSynchronously()
        if didEnterBackground, connectionState.isConnected {
            videoRenderer.handleSceneDidEnterBackground()
        }
        let focusTask = enqueueReconcileWorkspaceFocus(pauseReason: .sceneInactive)
        guard focusTask != nil || audioTask != nil || reconfirmCancelTask != nil else {
            return nil
        }
        let pendingReconfirmCancel = reconfirmCancelTask
        return Task { @MainActor in
            await pendingReconfirmCancel?.value
            await focusTask?.value
            await audioTask?.value
        }
    }

    @discardableResult
    private func endVisit() -> Task<Void, Never>? {
        revokeForegroundBiometricTrust()
        cancelWindowCheck()
        cancelPendingAskCheck()
        cancelPendingMacUnlockFlow(clearNotice: false)
        cancelPendingPasswordFillFlow(clearNotice: false)
        closeManualPasswordInput()
        stopApprovalCheck()
        return enqueueBiometricReconfirmCancel(clearNotice: false)
    }

    private func coverMacs(in targetWindows: [UIWindow]?) {
        let showsMacs = !pairedHosts.isEmpty || !discoveredHosts.isEmpty || pendingTailnetPairing != nil
        if showsMacs || firstScreen.sample != nil || pairingEntry != nil || privacyChoice.level != .relaxed {
            installCovers(in: targetWindows, isLockPageOpen: faceIDLockController.isLocked)
        }
    }

    var coverCells: Int? {
        frostCells(privacyChoice.cover, zoom: Double(shownStore.cursorState.zoomScale))
    }

    private func installCovers(in targetWindows: [UIWindow]?, isLockPageOpen: Bool = false) {
        privacy.settleTask?.cancel()
        privacyCoverCoordinator.installCoversSynchronously(
            in: targetWindows,
            cells: coverCells,
            picture: shownStore.videoRenderer.displayLayer,
            keepsFrost: isLockPageOpen
        )
    }

    private func hideSessionForLock(in targetWindows: [UIWindow]?) {
        installCovers(in: targetWindows)
        voiceRemote.forget()
        discardLaterSteps()
        stopWaitingForPlace()
        firstScreen.arrived = nil
        clearMenuState()
        cancelActivePowerActionTasks()
        cancelPendingWake()
        stopReconnecting()
        clearCareStateForLockOrPolicy()
        hideCleanupForLock()
        hideWindowsForLock()
        productivity.photos.isPickerPresented = false
        clearHostUpdateStateForLockOrPolicy()
        shownStore.videoRenderer.blankForPrivacy()
        firstScreen.sample?.store.closePageForLock()
    }

    func endBiometricPrompt(ownerApproved: Bool) {
        guard faceIDLockController.sceneState != .background, !faceIDLockController.isLocked else {
            return
        }
        if ownerApproved {
            grantForegroundBiometricTrust()
        }
        guard !isSceneActive, !isQuestionOpen else {
            return
        }
        faceIDLockController.startInterruption()
        guard !keepsLiveScreenDuringTransientInactive else {
            return
        }
        if !ownerApproved {
            coverMacs(in: nil)
        }
    }

    private func watchSharpScreen() {
        privacy.settleTask?.cancel()
        privacy.settleTask = Task { [weak self, pause = privacy.lookPause] in
            var quietLooks = 0
            while await (try? Task.sleep(for: pause)) != nil {
                guard let self, !isSceneActive else { return }
                if !isQuestionOpen {
                    faceIDLockController.startInterruption()
                }
                quietLooks = keepsLiveScreenDuringTransientInactive ? 0 : quietLooks + 1
                if quietLooks == 3 {
                    coverMacs(in: nil)
                    return
                }
            }
        }
    }

    private func clearCovers() {
        privacy.settleTask?.cancel()
        guard shownStore.videoRenderer.isWaitingForPicture else {
            privacyCoverCoordinator.removeCovers()
            return
        }
        privacy.settleTask = Task { [weak self] in
            await self?.waitForPicture()
            guard !Task.isCancelled, let self, isSceneActive else { return }
            privacyCoverCoordinator.removeCovers()
        }
    }

    func waitForPicture(longest: Duration = PrivacyRuntime.longestPictureWait) async {
        let end = ContinuousClock.now + longest
        let shown = shownStore
        while shown.connectionState.isConnected, shown.videoRenderer.isWaitingForPicture, !Task.isCancelled,
              end > .now {
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    func handleScenePhaseChange(_ phase: ScenePhase) async {
        await applyScenePhaseChangeSynchronously(phase)?.value
        await tailnetPolicyTail?.value
    }

    @discardableResult
    func unlockWithFaceID(byItself: Bool = false) async -> Bool {
        await finishUnlock(faceIDLockController.unlockSession(byItself: byItself))
    }

    @discardableResult
    func unlockWithPasscode() async -> Bool {
        guard privacyChoice.takesPasscode else {
            return false
        }
        return await finishUnlock(faceIDLockController.unlockSession(withPasscode: true))
    }

    private func grantTrustForAMatch() {
        if faceIDLockController.lastAuthOutcome == .authenticated {
            grantForegroundBiometricTrust()
        }
    }

    private func finishUnlock(_ unlocked: Bool) async -> Bool {
        guard unlocked else {
            handleSurfaceLaunchBiometricOutcome(unlocked: false)
            return false
        }
        grantTrustForAMatch()
        await resumeAfterLockCleared()
        handleSurfaceLaunchBiometricOutcome(unlocked: true)
        return true
    }

    func resumeAfterLockCleared() async {
        privacyCoverCoordinator.removeCovers()
        performPendingAlertActionIfReady()
        if isSceneActive {
            firstScreen.sample?.follow(.active)
        }
        if connectionState.isConnected, isSceneActive {
            videoRenderer.handleSceneDidBecomeActive()
            await reconcileWorkspaceFocus(pauseReason: .sceneInactive)
            await syncAudioLifecycleSynchronously()?.value
        }
    }
}
