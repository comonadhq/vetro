import CapturePipeline
import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters
import VirtualDisplayRuntime

struct VirtualDisplayApplyContext {
    let requestID: UUID
    let request: VirtualDisplayRequest
    let hadVirtualBefore: Bool
    let opEpoch: UInt64
    let sessionID: UUID
}

struct DisplayFallbackRequest {
    let requestID: UUID?
    let opEpoch: UInt64
    let reason: SurfaceUnavailableReason
    let rejection: SurfaceRejectionReason?
    let sessionID: UUID
}

struct DisplayActivationOptions {
    let displayID: UInt32?
    let isVirtual: Bool
    let aspect: DisplayAspect?
    let codec: VideoCodec
    let welcomeGate: WelcomeFrameGate
    var endsUserStop = false
}

extension HostSessionController {
    func withPendingSurfaceActivation<T>(
        sessionID: UUID,
        on host: HostSessionArbiter? = nil,
        _ body: () async -> T
    ) async -> T {
        let token = beginPendingSurfaceActivation()
        let result = await body()
        await endPendingSurfaceActivation(token, sessionID: sessionID, on: host)
        return result
    }

    func beginPendingSurfaceActivation() -> UUID {
        let token = UUID()
        surfaceState.pendingSurfaceActivationTokens.insert(token)
        return token
    }

    func endPendingSurfaceActivation(
        _ token: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter? = nil
    ) async {
        surfaceState.pendingSurfaceActivationTokens.remove(token)
        await drainDeferredUnlockRecoveryIfNeeded(sessionID: sessionID, on: host)
        await runDeferredWindowFallbackIfNeeded()
        await runDeferredDisplayCheckIfNeeded()
    }

    private func drainDeferredUnlockRecoveryIfNeeded(
        sessionID: UUID,
        on host: HostSessionArbiter? = nil
    ) async {
        guard surfaceState.pendingSurfaceActivationTokens.isEmpty,
              !surfaceState.isUnlockCaptureRestartInFlight,
              surfaceState.hasDeferredUnlockRecovery
        else {
            return
        }
        surfaceState.hasDeferredUnlockRecovery = false
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              !power.powerControlPort.isScreenLocked(),
              !surfaceState.isCaptureSuppressedByUserStop,
              let arbiter = host ?? sessionArbiter
        else {
            return
        }
        await reconcileCaptureAfterUnlock(sessionID: sessionID, on: arbiter)
    }

    func makeWindowSurfaceStartRequest(
        entry: AdvertisedWindowEntry,
        sessionID: UUID,
        streamID: UUID,
        on host: HostSessionArbiter
    ) -> WindowSurfaceStartRequest {
        WindowSurfaceStartRequest(
            ownerID: sessionID,
            streamID: streamID,
            entry: entry,
            codec: surfaceState.activeCodec,
            profile: activeCaptureProfile,
            callbacks: WindowSurfaceCallbacks(
                onWindowInactive: { [weak self] ownerID, callbackStreamID in
                    await self?.handleWindowInactiveEvent(ownerID: ownerID, streamID: callbackStreamID, on: host)
                },
                onWindowInactiveWithReason: { [weak self] ownerID, callbackStreamID, reason in
                    await self?.handleWindowInactiveEvent(
                        ownerID: ownerID,
                        streamID: callbackStreamID,
                        reason: reason,
                        on: host
                    )
                },
                onWindowGeometryChanged: { [weak self] ownerID, callbackStreamID, geometry in
                    await self?.handleWindowGeometryEvent(
                        ownerID: ownerID,
                        streamID: callbackStreamID,
                        geometry: geometry,
                        entry: entry,
                        on: host
                    )
                }
            )
        )
    }

    func handleWindowInactiveEvent(
        ownerID: UUID,
        streamID: UUID,
        reason: DisplayStreamInactiveReason = .systemInactive,
        on host: HostSessionArbiter
    ) async {
        guard isHosting, activeSessionID == ownerID else { return }
        guard surfaceState.activeWindowStreamID == streamID else {
            return await endPendingStartIfStopped(ownerID: ownerID, reason: reason)
        }
        if reason == .userStopped {
            surfaceState.activeWindowStreamID = nil
            await suppressCaptureAfterUserStop(sessionID: ownerID, on: host)
            await captureCoordinator.stop(ownerID: ownerID, streamID: streamID)
            return
        }
        if power.powerControlPort.isScreenLocked()
            || surfaceState.isUnlockCaptureRestartInFlight
            || surfaceState.hasDeferredUnlockRecovery {
            surfaceState.activeWindowStreamID = nil
            isCaptureActive = false
            if !power.powerControlPort.isScreenLocked(),
               !surfaceState.isCaptureSuppressedByUserStop,
               !surfaceState.hasDeferredUnlockRecovery,
               consumeInactiveFollowUpBudget() {
                surfaceState.hasDeferredUnlockRecovery = true
            }
            await captureCoordinator.stop(ownerID: ownerID, streamID: streamID)
            return
        }
        guard surfaceState.pendingSurfaceActivationTokens.isEmpty else {
            surfaceState.activeWindowStreamID = nil
            surfaceState.hasDeferredWindowFallback = true
            isCaptureActive = false
            await captureCoordinator.stop(ownerID: ownerID, streamID: streamID)
            return
        }
        await handleFocusedWindowGeometryInvalidated(sessionID: ownerID, on: host)
    }

    func handleDisplayInactiveEvent(
        ownerID: UUID,
        streamID: UUID,
        reason: DisplayStreamInactiveReason
    ) async {
        guard isHosting, activeSessionID == ownerID else { return }
        guard surfaceState.activeDisplayStreamID == streamID else {
            return await endPendingStartIfStopped(ownerID: ownerID, reason: reason)
        }
        surfaceState.activeDisplayStreamID = nil
        isCaptureActive = false
        if reason == .userStopped {
            await suppressCaptureAfterUserStop(sessionID: ownerID, on: sessionArbiter)
            return
        }
        if !power.powerControlPort.isScreenLocked(),
           !surfaceState.isCaptureSuppressedByUserStop,
           let arbiter = sessionArbiter,
           activeSessionWelcomeSent {
            if surfaceState.pendingSurfaceActivationTokens.isEmpty,
               !surfaceState.isUnlockCaptureRestartInFlight {
                if consumeInactiveFollowUpBudget() {
                    await restartCaptureAfterUnlock(sessionID: ownerID, on: arbiter)
                }
            } else if !surfaceState.hasDeferredUnlockRecovery, consumeInactiveFollowUpBudget() {
                surfaceState.hasDeferredUnlockRecovery = true
            }
        }
    }

    private func endPendingStartIfStopped(ownerID: UUID, reason: DisplayStreamInactiveReason) async {
        guard reason == .userStopped, !surfaceState.pendingSurfaceActivationTokens.isEmpty else {
            return
        }
        surfaceState.activeDisplayStreamID = nil
        surfaceState.activeWindowStreamID = nil
        await suppressCaptureAfterUserStop(sessionID: ownerID, on: sessionArbiter)
        await captureCoordinator.stop(ownerID: ownerID)
    }

    func suppressCaptureAfterUserStop(sessionID: UUID, on host: HostSessionArbiter?) async {
        isCaptureActive = false
        surfaceState.isCaptureSuppressedByUserStop = true
        endBlackScreens()
        alerts.waiting = nil
        approvalDesk.withdraw(forSession: sessionID)
        promptFillCoordinator.clearChallenge(forSession: sessionID)
        async let streams: Void = reconcileStreamsBesideThePicture(sessionID: sessionID, on: host)
        await inputEngine.invalidateSurface(sessionID: sessionID, reason: .captureFailed)
        await onlyThisDisplay?.turnOff()
        await streams
        if let host {
            await publishInputBlockIfChanged(sessionID: sessionID, on: host)
            await publishPasswordFillStateIfChanged(sessionID: sessionID, on: host)
        }
    }

    private func consumeInactiveFollowUpBudget() -> Bool {
        guard surfaceState.inactiveFollowUpLockCycleUsed != surfaceState.observedLockCycle else {
            return false
        }
        surfaceState.inactiveFollowUpLockCycleUsed = surfaceState.observedLockCycle
        return true
    }

    func handleAcceptedSurfaceInput(
        _ surfaceInput: SurfaceInput,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        lookAgainAtFrontApp(before: surfaceInput.event)
        if !surfaceInput.event.isOnlyAMove {
            await stopAsk(.fingerTookOver, sessionID: sessionID, on: host)
        }
        guard let phase = await acceptedInputPhase(sessionID: sessionID, on: host) else {
            return
        }
        await dispatchSurfaceInput(surfaceInput, sessionID: sessionID, phase: phase, on: host)
        if surfaceInput.event.canMoveTextFocus {
            textFocusMayHaveChanged(sessionID: sessionID, on: host)
        }
    }

    func acceptedInputPhase(sessionID: UUID, on host: HostSessionArbiter) async -> SessionPhase? {
        guard hasReadySurface, !isViewOnly, !isForcedViewOnly, !surfaceState.isCaptureSuppressedByUserStop else {
            return nil
        }
        if await refusesRegularInput(sessionID: sessionID, on: host) {
            return nil
        }
        if surfaceState.lastSentInputBlock != nil {
            await publishInputBlockIfChanged(sessionID: sessionID, on: host)
        }
        guard let phase = await host.sessionPhase(for: sessionID),
              isHosting, activeSessionID == sessionID, hasReadySurface, !isViewOnly, !isForcedViewOnly else {
            return nil
        }
        return await refusesRegularInput(sessionID: sessionID, on: host) ? nil : phase
    }

    func refusesRegularInput(sessionID: UUID, on host: HostSessionArbiter) async -> Bool {
        guard let blockReason = await regularInputBlockReason(sessionID: sessionID, on: host) else {
            return false
        }
        await inputEngine.releaseHeldInputsIfNeeded(reason: blockReason)
        await publishInputBlockIfChanged(sessionID: sessionID, on: host)
        return true
    }

    private func regularInputBlockReason(
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> InputReleaseReason? {
        if power.powerControlPort.isScreenLockedForInput() {
            return .screenLocked
        }
        if isRemoteInputPausedForLocalConfirmation {
            return .viewOnlyEnabled
        }
        let supportsPasswordInput = await host.negotiatedFeatures(for: sessionID)?.contains(.passwordTextFocus) == true
        if !supportsPasswordInput, power.powerControlPort.isSecureEventInputEnabled() {
            return .secureEventInputActive
        }
        return nil
    }

    func handleObservedScreenLockChange(_ isLocked: Bool, expectedEpoch: UInt64? = nil) async {
        guard isHosting else {
            return
        }
        if let expectedEpoch, hostingEpoch != expectedEpoch {
            return
        }
        let isLockedNow = power.powerControlPort.isScreenLocked()
        unlockCoordinator.noteScreenLock(isLocked, isLockedNow: isLockedNow)
        let effectiveLocked = isLocked || isLockedNow
        biometricUnlock.isScreenLocked = effectiveLocked
        if effectiveLocked {
            promptFillCoordinator.clearChallenge()
            await handleScreenLockForBiometricReconfirm()
            let sessionToNotify = activeSessionWelcomeSent ? activeSessionID : nil
            if sessionToNotify != nil {
                if isLocked {
                    surfaceState.observedLockCycle &+= 1
                }
                surfaceState.hasDeferredUnlockRecovery = false
            }
            await inputEngine.releaseHeldInputsIfNeeded(reason: .screenLocked)
            await stopFilesOnLockedMac()
            guard isHosting else {
                return
            }
            if let expectedEpoch, hostingEpoch != expectedEpoch {
                return
            }
            if let sessionID = sessionToNotify,
               activeSessionID == sessionID,
               activeSessionWelcomeSent,
               let arbiter = sessionArbiter {
                await sendHostLockStateIfNegotiated(sessionID: sessionID, on: arbiter)
                await publishPasswordFillStateIfChanged(sessionID: sessionID, on: arbiter)
                await publishInputBlockIfChanged(sessionID: sessionID, on: arbiter)
            }
            return
        }
        returnWindowsAfterUnlock()
        guard let sessionID = activeSessionID, let arbiter = sessionArbiter, activeSessionWelcomeSent else {
            await stopSessionEndAfterUnlock()
            return
        }
        acquireSessionHold(for: sessionID)
        if surfaceState.recoveredLockCycle != surfaceState.observedLockCycle {
            surfaceState.recoveredLockCycle = surfaceState.observedLockCycle
            surfaceState.inactiveFollowUpLockCycleUsed = nil
            if surfaceState.isCaptureSuppressedByUserStop {
                surfaceState.hasDeferredUnlockRecovery = false
            } else if !surfaceState.pendingSurfaceActivationTokens.isEmpty || surfaceState
                .isUnlockCaptureRestartInFlight {
                surfaceState.hasDeferredUnlockRecovery = true
            } else {
                surfaceState.hasDeferredUnlockRecovery = false
                await reconcileCaptureAfterUnlock(sessionID: sessionID, on: arbiter)
            }
        }
        await sendHostLockStateIfNegotiated(sessionID: sessionID, on: arbiter)
        await publishPasswordFillStateIfChanged(sessionID: sessionID, on: arbiter)
        await publishInputBlockIfChanged(sessionID: sessionID, on: arbiter)
    }

    private func reconcileCaptureAfterUnlock(sessionID: UUID, on arbiter: HostSessionArbiter) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              !power.powerControlPort.isScreenLocked(),
              !surfaceState.isCaptureSuppressedByUserStop,
              surfaceState.pendingSurfaceActivationTokens.isEmpty
        else {
            return
        }
        let displayStreamBefore = surfaceState.activeDisplayStreamID
        let windowStreamBefore = surfaceState.activeWindowStreamID
        let keyframeOutcome = await captureCoordinator.requestKeyframe(ownerID: sessionID)
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              !power.powerControlPort.isScreenLocked(),
              surfaceState.pendingSurfaceActivationTokens.isEmpty,
              surfaceState.activeDisplayStreamID == displayStreamBefore,
              surfaceState.activeWindowStreamID == windowStreamBefore
        else {
            return
        }
        switch keyframeOutcome {
        case .requested:
            break
        case .inactiveUserStopped:
            surfaceState.activeDisplayStreamID = nil
            surfaceState.activeWindowStreamID = nil
            await suppressCaptureAfterUserStop(sessionID: sessionID, on: arbiter)
        case .inactiveSystem:
            surfaceState.activeDisplayStreamID = nil
            surfaceState.activeWindowStreamID = nil
            isCaptureActive = false
            await restartCaptureAfterUnlock(sessionID: sessionID, on: arbiter)
        }
    }

    func restartCaptureAfterUnlock(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              !isCaptureActive,
              !power.powerControlPort.isScreenLocked(),
              !surfaceState.isCaptureSuppressedByUserStop,
              surfaceState.pendingSurfaceActivationTokens.isEmpty,
              !surfaceState.isUnlockCaptureRestartInFlight
        else {
            return
        }
        surfaceState.isUnlockCaptureRestartInFlight = true
        await restartActiveSurface(sessionID: sessionID, on: host)
        surfaceState.isUnlockCaptureRestartInFlight = false
        await drainDeferredUnlockRecoveryIfNeeded(sessionID: sessionID, on: host)
    }

    func restartActiveSurface(sessionID: UUID, on host: HostSessionArbiter) async {
        guard !surfaceState.isCaptureSuppressedByUserStop else {
            return
        }
        acquireSessionHold(for: sessionID, includeSystem: true, includeDisplay: true)
        let previousOutcome = surfaceState.activeOutcome
        let previousWindow = surfaceState.activeWindowEntry
        let opEpoch = beginSurfaceOperation()
        if await restorePreviousSurfaceAfterUnlock(
            previousOutcome: previousOutcome,
            previousWindow: previousWindow,
            opEpoch: opEpoch,
            sessionID: sessionID,
            on: host
        ) {
            return
        }
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID),
              !surfaceState.isCaptureSuppressedByUserStop
        else {
            return
        }
        let fallback = DisplayFallbackRequest(
            requestID: nil,
            opEpoch: opEpoch,
            reason: .noDisplays,
            rejection: nil,
            sessionID: sessionID
        )
        await fallbackToAvailableDisplay(fallback, on: host)
    }

    private func restorePreviousSurfaceAfterUnlock(
        previousOutcome: SurfaceOutcome?,
        previousWindow: AdvertisedWindowEntry?,
        opEpoch: UInt64,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch previousOutcome?.surface {
        case let .display(info):
            let gate = surfaceState.activeWelcomeGate ?? makeOpenWelcomeGate()
            let options = DisplayActivationOptions(
                displayID: info.displayID,
                isVirtual: info.isVirtual,
                aspect: info.aspect,
                codec: surfaceState.activeCodec,
                welcomeGate: gate
            )
            let result = await activateDisplaySurface(options, sessionID: sessionID)
            guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
                return true
            }
            guard case let .success(receipt) = result,
                  let outcome = try? SurfaceOutcome(
                      requestID: nil,
                      surfaceRevision: receipt.token.revision,
                      surface: receipt.surface,
                      rejection: nil
                  )
            else {
                return false
            }
            await publishSurfaceOutcome(outcome, sessionID: sessionID, on: host)
            return true
        case .window:
            guard let previousWindow else {
                return false
            }
            let activation = WindowSurfaceActivation(
                entry: previousWindow,
                requestID: nil,
                opEpoch: opEpoch,
                sessionID: sessionID,
                rejection: nil
            )
            await startVerifiedWindowSurface(activation, on: host)
            return true
        case .unavailable, nil:
            return false
        }
    }
}
