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
        if let alertDelivery { Task { await alertDelivery.resume() } }
        clearLeftOpenMac()
        if faceIDLockController.handleSceneDidBecomeActive() {
            grantForegroundBiometricTrust()
        }
        reconcileSurfaceLaunchLifecycle(didEnterBackground: false)
        let requiresSubscriptionCheck = entitlementAdapter.entitlementMode.requiresSubscriptionCheck
        if !faceIDLockController.shouldBlockVideoFrames {
            privacyCoverCoordinator.removeCovers()
            performPendingAlertActionIfReady()
            let audioTask = syncAudioLifecycleSynchronously()
            let focusTask: Task<Void, Never>?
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
        return hasActivePhonePasswordOverlay
            || passwordFillState.isAuthenticating
            || macUnlockState.isAuthenticating
            || isApprovalPromptOpen
            || ask.isCheckingPerson
            || isCheckingWindowButton
    }

    private func applyDeactivationPrivacy(
        didEnterBackground: Bool,
        targetWindows: [UIWindow]?
    ) -> Task<Void, Never>? {
        let preservesLiveOverlay = !didEnterBackground && keepsLiveScreenDuringTransientInactive
        rememberOpenMac()
        finishPhoneText()
        if !preservesLiveOverlay {
            phoneTyping.passwordInput?.clearAndForget()
        }
        voiceRemote.stopForBoundary()
        faceIDLockController.handleSceneWillDeactivateOrBackground(
            isBackground: didEnterBackground,
            preservesActiveOverlay: preservesLiveOverlay
        )
        var reconfirmCancelTask: Task<Void, Never>?
        if didEnterBackground {
            revokeForegroundBiometricTrust()
            saveLeftOpenMac()
            cancelWindowCheck()
            cancelPendingAskCheck()
            cancelPendingMacUnlockFlow(clearNotice: false)
            cancelPendingPasswordFillFlow(clearNotice: false)
            reconfirmCancelTask = enqueueBiometricReconfirmCancel(clearNotice: false)
            closeManualPasswordInput()
            stopApprovalCheck()
            if pendingHostUpdateReconnect != nil {
                stopReconnecting()
            } else if failoverStatus == .exhausted {
                cancelFailover()
            }
        }
        if faceIDLockController.shouldBlockVideoFrames {
            revokeForegroundBiometricTrust()
            cancelPendingAskCheck()
            cancelPendingMacUnlockFlow(clearNotice: false)
            cancelPendingPasswordFillFlow(clearNotice: false)
            reconfirmCancelTask = reconfirmCancelTask ?? enqueueBiometricReconfirmCancel(clearNotice: false)
            closeManualPasswordInput()
            stopApprovalCheck()
            hideSessionForLock(in: targetWindows)
        } else if !preservesLiveOverlay {
            coverMacs(in: targetWindows)
        }
        isSceneActive = false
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

    private func coverMacs(in targetWindows: [UIWindow]?) {
        let showsPairing = pairingEntry != nil && !firstScreen.isCameraQuestionDue()
        if !pairedHosts.isEmpty || !discoveredHosts.isEmpty || pendingTailnetPairing != nil || showsPairing {
            privacyCoverCoordinator.installCoversSynchronously(in: targetWindows)
        }
    }

    private func hideSessionForLock(in targetWindows: [UIWindow]?, keepsWantedPlace: Bool = false) {
        discardLaterSteps()
        if !keepsWantedPlace {
            stopWaitingForPlace()
        }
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
        videoRenderer.blankForPrivacy()
        privacyCoverCoordinator.installCoversSynchronously(in: targetWindows)
    }

    func endBiometricPrompt(_ token: UUID?, ownerApproved: Bool) {
        guard faceIDLockController.endExternalBiometricPrompt(token, ownerApproved: ownerApproved) else {
            if ownerApproved,
               faceIDLockController.sceneState != .background,
               !faceIDLockController.shouldBlockVideoFrames {
                grantForegroundBiometricTrust()
            }
            if !ownerApproved, !isSceneActive, !keepsLiveScreenDuringTransientInactive {
                coverMacs(in: nil)
            }
            return
        }
        hideSessionForLock(in: nil, keepsWantedPlace: ownerApproved)
        reconcileSurfaceLaunchLifecycle(didEnterBackground: false)
        _ = syncAudioLifecycleSynchronously()
    }

    func handleScenePhaseChange(_ phase: ScenePhase) async {
        await applyScenePhaseChangeSynchronously(phase)?.value
        await tailnetPolicyTail?.value
    }

    @discardableResult
    func unlockWithFaceID() async -> Bool {
        let unlocked = await faceIDLockController.unlockSession()
        guard unlocked else {
            handleSurfaceLaunchBiometricOutcome(unlocked: false)
            return false
        }
        if faceIDLockController.lastAuthOutcome == .authenticated {
            grantForegroundBiometricTrust()
        }
        await resumeAfterLockCleared()
        handleSurfaceLaunchBiometricOutcome(unlocked: true)
        return true
    }

    @discardableResult
    func disableAppLockWithFaceID() async -> Bool {
        let disabled = await faceIDLockController.disableLock()
        guard disabled else {
            handleSurfaceLaunchBiometricOutcome(unlocked: false)
            return false
        }
        await resumeAfterLockCleared()
        handleSurfaceLaunchBiometricOutcome(unlocked: true)
        return true
    }

    private func resumeAfterLockCleared() async {
        privacyCoverCoordinator.removeCovers()
        performPendingAlertActionIfReady()
        if connectionState.isConnected, isSceneActive {
            videoRenderer.handleSceneDidBecomeActive()
            await reconcileWorkspaceFocus(pauseReason: .sceneInactive)
            await syncAudioLifecycleSynchronously()?.value
        }
    }
}
