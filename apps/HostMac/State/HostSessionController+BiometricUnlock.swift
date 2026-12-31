import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters

struct HostBiometricUnlockState: Equatable, Sendable {
    var isEnabled: Bool
    var isPromptFillEnabled: Bool
    var isConfigured: Bool
    var isScreenLocked: Bool
    var hasPendingErase: Bool
    var lastErrorMessage: String?

    @MainActor
    init(coordinator: HostBiometricUnlockCoordinator, isScreenLocked: Bool) {
        isEnabled = coordinator.isOptedIn
        isPromptFillEnabled = coordinator.isPromptFillOptedIn
        isConfigured = coordinator.hasStoredPassword
        self.isScreenLocked = isScreenLocked
        hasPendingErase = coordinator.hasPendingErase
        lastErrorMessage = nil
    }

    var isReady: Bool {
        isEnabled && isConfigured && !hasPendingErase
    }

    var isPromptFillReady: Bool {
        isReady && isPromptFillEnabled
    }
}

extension HostSessionController {
    func syncBiometricUnlockState() {
        let wasPendingErase = biometricUnlock.hasPendingErase
        biometricUnlock.isEnabled = unlockCoordinator.isOptedIn
        biometricUnlock.isPromptFillEnabled = unlockCoordinator.isPromptFillOptedIn
        biometricUnlock.isConfigured = unlockCoordinator.hasStoredPassword
        biometricUnlock.isScreenLocked = power.powerControlPort.isScreenLocked()
        biometricUnlock.hasPendingErase = unlockCoordinator.hasPendingErase
        if wasPendingErase, !biometricUnlock.hasPendingErase {
            biometricUnlock.lastErrorMessage = nil
        }
    }

    func enableRemoteUnlock(
        password: String,
        enablePromptFill: Bool = false
    ) async throws(HostUnlockPasswordStoreError) {
        biometricUnlock.lastErrorMessage = nil
        do {
            try await unlockCoordinator.enableRemoteUnlock(
                password: password,
                enablePromptFill: enablePromptFill,
                auditWriter: care.unlockAuditWriter
            )
        } catch {
            biometricUnlock.lastErrorMessage = error == .emptyPassword
                ? "Enter your Mac login password."
                : HostKeychainProblem.savedPassword.message
            syncBiometricUnlockState()
            throw error
        }
        syncBiometricUnlockState()
        await broadcastCurrentHostLockState()
        await broadcastCurrentPasswordFillState()
    }

    @discardableResult
    func disableRemoteUnlock() async -> Bool {
        biometricUnlock.lastErrorMessage = nil
        promptFillCoordinator.clearChallenge()
        let erased = await unlockCoordinator.eraseOnDisableOrRevoke(
            reason: .disabled,
            deviceName: "This Mac",
            peerKeyFingerprint: "local_owner",
            auditWriter: care.unlockAuditWriter
        )
        if !erased {
            biometricUnlock.lastErrorMessage = HostKeychainProblem.passwordLeft.message
        }
        syncBiometricUnlockState()
        await broadcastCurrentHostLockState()
        await broadcastCurrentPasswordFillState()
        return erased
    }

    @discardableResult
    func retryPendingUnlockPasswordErase() async -> Bool {
        biometricUnlock.lastErrorMessage = nil
        promptFillCoordinator.clearChallenge()
        let erased = await unlockCoordinator.retryPendingErase()
        if !erased {
            biometricUnlock.lastErrorMessage = HostKeychainProblem.passwordLeft.message
        }
        syncBiometricUnlockState()
        await broadcastCurrentHostLockState()
        await broadcastCurrentPasswordFillState()
        return erased
    }

    func eraseRemoteUnlockOnPeerRevocation(
        revokedPeerName: String,
        revokedPeerPublicKey: NoisePublicKey
    ) async {
        promptFillCoordinator.clearChallenge()
        let erased = await unlockCoordinator.eraseOnDisableOrRevoke(
            reason: .erasedOnRevoke,
            deviceName: revokedPeerName,
            peerKeyFingerprint: CareAuditFormatter.peerKeyFingerprint(for: revokedPeerPublicKey),
            auditWriter: care.unlockAuditWriter
        )
        if !erased {
            biometricUnlock.lastErrorMessage = HostKeychainProblem.passwordLeft.message
            lastError = HostErrorNotice(area: .session, message: HostKeychainProblem.passwordLeft.message)
        }
        syncBiometricUnlockState()
        await broadcastCurrentPasswordFillState()
    }

    func disarmSessionSubsystems(
        forSession sessionID: UUID? = nil,
        careReason: CareActionStatus = .refusedNotReady,
        remoteUpdateReason: HostUpdateFailureReason? = nil
    ) {
        if let sessionID {
            power.callGate.disarm(.session(sessionID))
        } else {
            power.callGate.disarmSessions()
        }
        disarmAndClearCareState(forSession: sessionID, reason: careReason)
        disarmAndCancelRemoteUpdate(forSession: sessionID, notifyReason: remoteUpdateReason)
        unlockCoordinator.clearChallenge(forSession: sessionID)
        promptFillCoordinator.clearChallenge(forSession: sessionID)
        stopApprovedWork(forSession: sessionID)
        cancelMenuSearch()
        productivity.pointKindTask?.cancel()
        productivity.pointQuestionGeneration &+= 1
        productivity.clientTouchAnchor = nil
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

    private var canControlLockScreen: Bool {
        accessibilityChecker.isAccessibilityTrusted() && accessibilityChecker.canControl(.everyApp)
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
        let accessibilityTrusted = canControlLockScreen
        if !accessibilityTrusted {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        let gates = UnlockRuntimeGates(
            isViewOnly: isViewOnly || isForcedViewOnly,
            isAccessibilityTrusted: accessibilityTrusted,
            unlockSessionState: power.powerControlPort.unlockSessionState(),
            isPeerPaired: isPaired
        )
        let outcome = await unlockCoordinator.issueChallenge(
            requestID: requestID,
            peer: peer,
            gates: gates,
            auditWriter: care.unlockAuditWriter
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
                self?.canControlLockScreen ?? false
            },
            unlockSessionState: { [weak self] in
                self?.power.powerControlPort.unlockSessionState() ?? .blocked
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
                defer { self.unlockPasswordInjector.releaseVirtualInputs(closingVirtualKeyboard: true) }
                return await HostUnlockPasswordTyper.typeLoginPassword(
                    password,
                    using: self.unlockPasswordInjector,
                    preReturnSettleDelay: self.unlockCoordinator.preReturnSettleDelay,
                    settle: { [weak self] duration in
                        guard let self else { return }
                        try? await sleepPowerClock(on: self.unlockCoordinator.unlockClock, duration: duration)
                    },
                    isStillAuthorized: isStillAuthorized
                )
            }
        )
        let result = await unlockCoordinator.evaluateApproval(
            approval,
            peer: peer,
            hooks: hooks,
            auditWriter: care.unlockAuditWriter
        )
        await showProblems(of: result)
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        await sendControl(.unlockResult(result), sessionID: sessionID, on: host)
        if result.status == .unlocked, activeSessionID == sessionID {
            await handleObservedScreenLockChange(false)
        }
    }

    private func showProblems(of result: UnlockResultPayload) async {
        syncBiometricUnlockState()
        if unlockCoordinator.hasLogFailure {
            lastError = HostErrorNotice(
                area: .session,
                message: "Vetro did not unlock this Mac, because it could not write its log. Free some disk space."
            )
        }
        if result.status == .refusedAccessibilityDenied {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
    }

    private func verifiedUnlockPeer(sessionID: UUID, on host: HostSessionArbiter) async -> SessionPeer? {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let peerPublicKey = activePeerPublicKey,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.biometricLockScreenUnlock)
        else {
            return nil
        }
        return SessionPeer(
            sessionID: sessionID,
            peerPublicKey: peerPublicKey,
            deviceName: activePeerName ?? "Paired iPhone"
        )
    }
}
