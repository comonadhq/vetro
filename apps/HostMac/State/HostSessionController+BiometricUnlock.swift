import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters

struct HostBiometricUnlockState: Equatable, Sendable {
    var isEnabled: Bool
    var isConfigured: Bool
    var isScreenLocked: Bool
    var lastErrorMessage: String?

    @MainActor
    init(coordinator: HostBiometricUnlockCoordinator, isScreenLocked: Bool) {
        isEnabled = coordinator.isOptedIn
        isConfigured = coordinator.hasStoredPassword
        self.isScreenLocked = isScreenLocked
        lastErrorMessage = nil
    }

    var isReady: Bool {
        isEnabled && isConfigured
    }
}

extension HostSessionController {
    func beginPendingSurfaceActivation() -> UUID {
        let token = UUID()
        surfaceState.pendingSurfaceActivationTokens.insert(token)
        return token
    }

    func endPendingSurfaceActivation(_ token: UUID) {
        surfaceState.pendingSurfaceActivationTokens.remove(token)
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

    func handleDisplayInactiveEvent(
        ownerID: UUID,
        streamID: UUID,
        reason: DisplayStreamInactiveReason
    ) async {
        guard isHosting, activeSessionID == ownerID, surfaceState.activeDisplayStreamID == streamID else {
            return
        }
        surfaceState.activeDisplayStreamID = nil
        isCaptureActive = false
        if reason == .userStopped {
            surfaceState.isCaptureSuppressedByUserStop = true
            return
        }
        if !power.powerControlPort.isScreenLocked(),
           !surfaceState.isCaptureSuppressedByUserStop,
           let arbiter = sessionArbiter,
           activeSessionWelcomeSent {
            await restartCaptureAfterUnlock(sessionID: ownerID, on: arbiter)
        }
    }

    func syncBiometricUnlockState() {
        biometricUnlock.isEnabled = unlockCoordinator.isOptedIn
        biometricUnlock.isConfigured = unlockCoordinator.hasStoredPassword
        biometricUnlock.isScreenLocked = power.powerControlPort.isScreenLocked()
    }

    func enableRemoteUnlock(password: String) async throws(HostUnlockPasswordStoreError) {
        biometricUnlock.lastErrorMessage = nil
        do {
            try await unlockCoordinator.enableRemoteUnlock(password: password, auditWriter: care.auditWriter)
        } catch {
            biometricUnlock.lastErrorMessage = error == .emptyPassword
                ? "Enter your Mac login password."
                : "Vetro could not save the password to your Mac Keychain."
            syncBiometricUnlockState()
            throw error
        }
        syncBiometricUnlockState()
        await broadcastCurrentHostLockState()
    }

    @discardableResult
    func disableRemoteUnlock() async -> Bool {
        biometricUnlock.lastErrorMessage = nil
        let erased = await unlockCoordinator.eraseOnDisableOrRevoke(
            reason: .disabled,
            deviceName: "This Mac",
            peerKeyFingerprint: "local_owner",
            auditWriter: care.auditWriter
        )
        if !erased {
            biometricUnlock.lastErrorMessage = "Remote unlock is off, but the Mac Keychain item could not be deleted."
        }
        syncBiometricUnlockState()
        await broadcastCurrentHostLockState()
        return erased
    }

    func eraseRemoteUnlockOnPeerRevocation(
        revokedPeerName: String,
        revokedPeerPublicKey: NoisePublicKey
    ) async {
        let erased = await unlockCoordinator.eraseOnDisableOrRevoke(
            reason: .erasedOnRevoke,
            deviceName: revokedPeerName,
            peerKeyFingerprint: CareAuditFormatter.peerKeyFingerprint(for: revokedPeerPublicKey),
            auditWriter: care.auditWriter
        )
        if !erased {
            lastError = HostErrorNotice(
                area: .session,
                message: "Remote unlock turned off after device removal, but the Keychain item could not be erased."
            )
        }
        syncBiometricUnlockState()
        await broadcastCurrentHostLockState()
    }

    func disarmSessionSubsystems(
        forSession sessionID: UUID? = nil,
        careReason: CareActionStatus = .refusedNotReady,
        remoteUpdateReason: HostUpdateFailureReason? = nil
    ) {
        power.sleepGate.disarm(ifMatching: sessionID)
        disarmAndClearCareState(forSession: sessionID, reason: careReason)
        disarmAndCancelRemoteUpdate(forSession: sessionID, notifyReason: remoteUpdateReason)
        unlockCoordinator.clearChallenge(forSession: sessionID)
    }

    func handleBiometricUnlockControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        switch message {
        case let .requestUnlockChallenge(requestID):
            await handleRequestUnlockChallenge(requestID: requestID, sessionID: sessionID, on: host)
            return true
        case let .submitUnlockApproval(approval):
            await handleSubmitUnlockApproval(approval, sessionID: sessionID, on: host)
            return true
        default:
            return false
        }
    }

    func sendInitialHostLockStateIfNegotiated(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.biometricLockScreenUnlock)
        else {
            return
        }
        unlockCoordinator.refreshConfiguredState()
        let locked = power.powerControlPort.isScreenLocked()
        syncBiometricUnlockState()
        let payload = unlockCoordinator.currentLockState(isScreenLocked: locked)
        guard payload.isScreenLocked || payload.isRemoteUnlockEnabled || payload.isRemoteUnlockConfigured else {
            return
        }
        await sendControl(.hostLockState(payload), sessionID: sessionID, on: host)
    }

    func sendHostLockStateIfNegotiated(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.biometricLockScreenUnlock)
        else {
            return
        }
        unlockCoordinator.refreshConfiguredState()
        let locked = power.powerControlPort.isScreenLocked()
        syncBiometricUnlockState()
        let payload = unlockCoordinator.currentLockState(isScreenLocked: locked)
        await sendControl(.hostLockState(payload), sessionID: sessionID, on: host)
    }

    func broadcastCurrentHostLockState() async {
        guard let sessionID = activeSessionID, let arbiter = sessionArbiter else {
            return
        }
        await sendHostLockStateIfNegotiated(sessionID: sessionID, on: arbiter)
    }

    func handleObservedScreenLockChange(_ isLocked: Bool, expectedEpoch: UInt64? = nil) async {
        guard isHosting else {
            return
        }
        if let expectedEpoch, hostingEpoch != expectedEpoch {
            return
        }
        biometricUnlock.isScreenLocked = isLocked
        guard let sessionID = activeSessionID, let arbiter = sessionArbiter, activeSessionWelcomeSent else {
            return
        }
        if !isLocked,
           !surfaceState.isCaptureSuppressedByUserStop,
           surfaceState.pendingSurfaceActivationTokens.isEmpty {
            if !isCaptureActive {
                await restartCaptureAfterUnlock(sessionID: sessionID, on: arbiter)
            } else {
                let displayStreamBefore = surfaceState.activeDisplayStreamID
                let windowStreamBefore = surfaceState.activeWindowStreamID
                let keyframeOutcome = await captureCoordinator.requestKeyframe(ownerID: sessionID)
                let sameStreams = isHosting
                    && activeSessionID == sessionID
                    && activeSessionWelcomeSent
                    && surfaceState.pendingSurfaceActivationTokens.isEmpty
                    && surfaceState.activeDisplayStreamID == displayStreamBefore
                    && surfaceState.activeWindowStreamID == windowStreamBefore
                switch keyframeOutcome {
                case .requested:
                    break
                case .inactiveUserStopped:
                    if sameStreams {
                        surfaceState.activeDisplayStreamID = nil
                        surfaceState.activeWindowStreamID = nil
                        isCaptureActive = false
                        surfaceState.isCaptureSuppressedByUserStop = true
                    }
                case .inactiveSystem:
                    if sameStreams {
                        surfaceState.activeDisplayStreamID = nil
                        surfaceState.activeWindowStreamID = nil
                        isCaptureActive = false
                        await restartCaptureAfterUnlock(sessionID: sessionID, on: arbiter)
                    }
                }
            }
        }
        await sendHostLockStateIfNegotiated(sessionID: sessionID, on: arbiter)
    }

    func restartCaptureAfterUnlock(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              !isCaptureActive,
              !surfaceState.isCaptureSuppressedByUserStop,
              surfaceState.pendingSurfaceActivationTokens.isEmpty,
              !surfaceState.isUnlockCaptureRestartInFlight
        else {
            return
        }
        surfaceState.isUnlockCaptureRestartInFlight = true
        defer { surfaceState.isUnlockCaptureRestartInFlight = false }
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
        guard isSurfaceOperationCurrent(opEpoch, sessionID: sessionID) else {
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

    private func handleRequestUnlockChallenge(
        requestID: UUID,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard let peer = await verifiedUnlockPeer(sessionID: sessionID, on: host) else {
            return
        }
        let isPaired = await (try? peerStore.containsPeer(publicKey: peer.peerPublicKey)) ?? false
        let accessibilityTrusted = accessibilityChecker.isAccessibilityTrusted()
        if !accessibilityTrusted {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        let gates = UnlockRuntimeGates(
            isViewOnly: isViewOnly || isForcedViewOnly,
            isAccessibilityTrusted: accessibilityTrusted,
            isScreenLocked: power.powerControlPort.isScreenLocked(),
            isPeerPaired: isPaired
        )
        let outcome = await unlockCoordinator.issueChallenge(
            requestID: requestID,
            peer: peer,
            gates: gates,
            auditWriter: care.auditWriter
        )
        syncBiometricUnlockState()
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        switch outcome {
        case let .issued(challenge):
            await sendControl(.unlockChallenge(challenge), sessionID: sessionID, on: host)
        case let .refused(status):
            let result = UnlockResultPayload(requestID: requestID, status: status)
            await sendControl(.unlockResult(result), sessionID: sessionID, on: host)
        }
    }

    private func handleSubmitUnlockApproval(
        _ approval: UnlockApprovalPayload,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard let peer = await verifiedUnlockPeer(sessionID: sessionID, on: host) else {
            return
        }
        let peerPublicKey = peer.peerPublicKey
        let hooks = UnlockExecutionHooks(
            isViewOnly: { [weak self] in
                guard let self else { return true }
                return self.isViewOnly || self.isForcedViewOnly
            },
            isAccessibilityTrusted: { [weak self] in
                self?.accessibilityChecker.isAccessibilityTrusted() ?? false
            },
            isScreenLocked: { [weak self] in
                self?.power.powerControlPort.isScreenLocked() ?? false
            },
            isPeerPaired: { [weak self] in
                guard let self else { return false }
                return await (try? self.peerStore.containsPeer(publicKey: peerPublicKey)) ?? false
            },
            wakeDisplay: { [weak self] in
                self?.power.powerControlPort.wakeDisplayForUnlock() ?? false
            },
            releaseAllInputs: { [weak self] in
                await self?.inputEngine.releaseAllInputs(reason: .biometricUnlock)
            },
            typePassword: { [weak self] password, isStillAuthorized in
                guard let self else { return false }
                return HostUnlockPasswordTyper.typeLoginPassword(
                    password,
                    using: self.unlockPasswordInjector,
                    isStillAuthorized: isStillAuthorized
                )
            }
        )
        let result = await unlockCoordinator.evaluateApproval(
            approval,
            peer: peer,
            hooks: hooks,
            auditWriter: care.auditWriter
        )
        syncBiometricUnlockState()
        if result.status == .refusedAccessibilityDenied {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        await sendControl(.unlockResult(result), sessionID: sessionID, on: host)
        if result.status == .unlocked {
            await handleObservedScreenLockChange(false)
        }
    }

    private func verifiedUnlockPeer(sessionID: UUID, on host: HostSessionArbiter) async -> UnlockPeerContext? {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let peerPublicKey = activePeerPublicKey,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.biometricLockScreenUnlock)
        else {
            return nil
        }
        return UnlockPeerContext(
            sessionID: sessionID,
            peerPublicKey: peerPublicKey,
            deviceName: activePeerName ?? "Paired iPhone"
        )
    }
}
