import CoreProtocol
import Foundation
import InputEngine
import NetworkAdapters

struct HostUnlockParts {
    let coordinator: HostBiometricUnlockCoordinator
    let promptFill: HostPasswordPromptFillCoordinator
    let desk: HostApprovalDesk
    let state: HostBiometricUnlockState
}

extension HostSessionController {
    static func makeUnlock(
        _ services: HostUnlockServices,
        _ enableBonjour: Bool,
        _ clock: @escaping HostQuicServer.Clock,
        _ power: HostPowerState
    ) -> HostUnlockParts {
        let coordinator = HostBiometricUnlockCoordinator(
            services: services,
            enableBonjour: enableBonjour,
            clock: clock
        )
        let promptFill = HostPasswordPromptFillCoordinator(
            unlockCoordinator: coordinator,
            services: services,
            clock: clock
        )
        let unlock = HostBiometricUnlockState(coordinator: coordinator, isScreenLocked: power.isLocked)
        return HostUnlockParts(
            coordinator: coordinator,
            promptFill: promptFill,
            desk: HostApprovalDesk(services: services),
            state: unlock
        )
    }

    static func resolveRevokeMarkStore(
        _ explicit: (any RevokeMarkStore)?,
        peerStore: any PeerStore
    ) -> any RevokeMarkStore {
        explicit ?? ((peerStore as? KeychainPeerStore)?.makeDefaultRevokeMarkStore() ?? InMemoryRevokeMarkStore())
    }

    static func resolveWakeMACResolver(
        _ explicit: (@Sendable () -> [MACAddress])?,
        enableBonjour: Bool
    ) -> @Sendable () -> [MACAddress] {
        if let explicit {
            return explicit
        }
        if enableBonjour {
            return { HostNetworkAddressResolver.preferredWakeMACAddresses() }
        }
        return { [] }
    }

    static func resolveShortcutReader(
        _ services: HostProductivityServices,
        enableBonjour: Bool
    ) -> any SymbolicHotKeyReading {
        services.gestureShortcutReader
            ?? (enableBonjour ? SystemSymbolicHotKeyReader() : MatchingSymbolicHotKeyReader())
    }

    @discardableResult
    func setPromptFillEnabled(_ enabled: Bool) async -> Bool {
        guard enabled else {
            let erased = await disableRemoteUnlock()
            _ = await unlockCoordinator.recordPromptFillOptInAudit(
                enabled: false,
                auditWriter: care.unlockAuditWriter
            )
            return erased
        }
        biometricUnlock.lastErrorMessage = nil
        let changed = await unlockCoordinator.setPromptFillEnabled(true, auditWriter: care.unlockAuditWriter)
        syncBiometricUnlockState()
        await broadcastCurrentPasswordFillState()
        return changed
    }

    func handlePasswordFillControlMessage(
        _ message: ControlMessage,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async -> Bool {
        guard case let .passwordFill(fillMessage) = message else {
            return false
        }
        switch fillMessage {
        case let .requestChallenge(requestID, target):
            await handleRequestPasswordFillChallenge(
                requestID: requestID,
                target: target,
                sessionID: sessionID,
                on: host
            )
            return true
        case let .submitApproval(approval):
            await handleSubmitPasswordFillApproval(approval, sessionID: sessionID, on: host)
            return true
        case .state, .challenge, .result:
            return true
        }
    }

    func sendInitialPasswordFillStateIfNegotiated(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.passwordPromptFill)
        else {
            return
        }
        let state = currentPasswordFillState()
        syncBiometricUnlockState()
        guard surfaceState.lastSentPasswordFillState != state else {
            return
        }
        surfaceState.lastSentPasswordFillState = state
        guard state.isEnabled || state.isConfigured || state.isSecureInputActive || state.activeAlertID != nil else {
            return
        }
        await sendControl(.passwordFill(.state(state)), sessionID: sessionID, on: host)
    }

    func publishPasswordFillStateIfChanged(sessionID: UUID, on host: HostSessionArbiter) async {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.passwordPromptFill)
        else {
            return
        }
        let state = currentPasswordFillState()
        syncBiometricUnlockState()
        guard surfaceState.lastSentPasswordFillState != state else {
            return
        }
        surfaceState.lastSentPasswordFillState = state
        await sendControl(.passwordFill(.state(state)), sessionID: sessionID, on: host)
    }

    func broadcastCurrentPasswordFillState() async {
        guard let sessionID = activeSessionID, let arbiter = sessionArbiter else {
            return
        }
        await publishPasswordFillStateIfChanged(sessionID: sessionID, on: arbiter)
    }

    func prepareVirtualKeyboardInBackground() {
        prepareVirtualKeyboardTask?.cancel()
        let injector = unlockPasswordInjector
        prepareVirtualKeyboardTask = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return }
            injector.prepareVirtualKeyboard()
        }
    }

    func cancelVirtualKeyboardPreparation() {
        prepareVirtualKeyboardTask?.cancel()
        prepareVirtualKeyboardTask = nil
    }

    private func currentPasswordFillState() -> PasswordFillStatePayload {
        let isReady = isUnlockedSecureInputReadyForPasswordFill()
        let activeAlertID = correlatedPasswordPromptAlertID()
        return promptFillCoordinator.currentState(
            isUnlockedSecureInputReady: isReady,
            activeAlertID: activeAlertID
        )
    }

    private func correlatedPasswordPromptAlertID() -> UUID? {
        guard !power.powerControlPort.isScreenLockedForInput(),
              let active = alerts.activePasswordPromptAlert,
              let open = macPromptFinder.openPrompt(),
              open.prompt.supportsBiometricPasswordFill,
              open.window == active.window
        else {
            return nil
        }
        return active.alertID
    }

    private var sharedWindowOwnerPIDForPasswordFill: Int32? {
        if case let .window(shown) = activeSurfaceOutcome?.surface {
            return shown.identity.ownerPID
        }
        return nil
    }

    private func isUnlockedSecureInputReadyForPasswordFill() -> Bool {
        guard !surfaceState.isCaptureSuppressedByUserStop,
              !isScreenRecordingUnavailable,
              hasReadySurface,
              !power.powerControlPort.isScreenLockedForInput(),
              power.powerControlPort.unlockSessionState().isUnlockedOnActiveConsole,
              power.powerControlPort.isSecureEventInputEnabled()
        else {
            return false
        }
        if let sharedOwnerPID = sharedWindowOwnerPIDForPasswordFill {
            let focusedPID = currentFocusedPasswordRecipient()?.processID ?? frontmostAppObserver.frontmostProcessID
            guard focusedPID == sharedOwnerPID else {
                return false
            }
        }
        return macPromptFinder.openPrompt()?.prompt.isPermissionPrompt != true
    }

    private func handleRequestPasswordFillChallenge(
        requestID: UUID,
        target: PasswordFillTarget,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard let peer = await verifiedPasswordFillPeer(sessionID: sessionID, on: host) else {
            return
        }
        let isPaired = await (try? peerStore.containsPeer(publicKey: peer.peerPublicKey)) ?? false
        let accessibilityTrusted = canControlAllMacApps
        if !accessibilityTrusted {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        let gates = currentPasswordFillGates(isPeerPaired: isPaired, accessibilityTrusted: accessibilityTrusted)
        let outcome = await promptFillCoordinator.issueChallenge(
            requestID: requestID,
            target: target,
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
            prepareVirtualKeyboardInBackground()
            await sendControl(.passwordFill(.challenge(challenge)), sessionID: sessionID, on: host)
        case let .refused(status):
            await sendControl(
                .passwordFill(.result(PasswordFillResultPayload(requestID: requestID, status: status))),
                sessionID: sessionID,
                on: host
            )
        }
    }

    private func handleSubmitPasswordFillApproval(
        _ approval: PasswordFillApprovalPayload,
        sessionID: UUID,
        on host: HostSessionArbiter
    ) async {
        guard let peer = await verifiedPasswordFillPeer(sessionID: sessionID, on: host) else {
            return
        }
        let peerPublicKey = peer.peerPublicKey
        let hooks = PasswordFillExecutionHooks(
            liveGates: { [weak self] in
                guard let self else {
                    return PasswordFillRuntimeGates(
                        isViewOnly: true,
                        isAccessibilityTrusted: false,
                        isCaptureSuppressed: true,
                        isScreenLockedForInput: true,
                        unlockSessionState: .blocked,
                        isSecureEventInputEnabled: false,
                        openMacPrompt: nil,
                        focusedRecipient: nil,
                        isPeerPaired: false
                    )
                }
                return self.currentPasswordFillGates(isPeerPaired: true)
            },
            isPeerPaired: { [weak self] in
                guard let self else { return false }
                return await (try? self.peerStore.containsPeer(publicKey: peerPublicKey)) ?? false
            },
            releaseAllInputs: { [weak self] in
                await self?.inputEngine.releaseAllInputs(reason: .biometricUnlock)
            },
            typePassword: { [weak self] password, submitReturn, isStillAuthorized in
                guard let self else { return false }
                defer { self.unlockPasswordInjector.releaseVirtualInputs(closingVirtualKeyboard: true) }
                return await HostUnlockPasswordTyper.typePromptPassword(
                    password,
                    submitReturn: submitReturn,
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
        let result = await promptFillCoordinator.evaluateApproval(
            approval,
            peer: peer,
            hooks: hooks,
            auditWriter: care.unlockAuditWriter
        )
        await showPasswordFillProblems(of: result)
        guard isHosting, activeSessionID == sessionID, activeSessionWelcomeSent else {
            return
        }
        await sendControl(.passwordFill(.result(result)), sessionID: sessionID, on: host)
        await publishPasswordFillStateIfChanged(sessionID: sessionID, on: host)
    }

    private func showPasswordFillProblems(of result: PasswordFillResultPayload) async {
        syncBiometricUnlockState()
        if promptFillCoordinator.hasLogFailure {
            lastError = HostErrorNotice(
                area: .session,
                message: "Vetro did not fill the password, because it could not write its log. Free some disk space."
            )
        }
        if result.status == .refusedAccessibilityDenied {
            _ = await ensureAccessibilityTrustedOrForceViewOnly(releaseHeldInputsOnLoss: true, notifyClient: true)
        }
    }

    private func currentPasswordFillGates(
        isPeerPaired: Bool,
        accessibilityTrusted: Bool? = nil
    ) -> PasswordFillRuntimeGates {
        let locked = power.powerControlPort.isScreenLockedForInput()
        let openPrompt = locked ? nil : macPromptFinder.openPrompt()
        return PasswordFillRuntimeGates(
            isViewOnly: isViewOnly || isForcedViewOnly || isRemoteInputPausedForLocalConfirmation,
            isAccessibilityTrusted: accessibilityTrusted ?? canControlAllMacApps,
            isCaptureSuppressed: surfaceState.isCaptureSuppressedByUserStop
                || isScreenRecordingUnavailable
                || !screenRecordingChecker.isScreenRecordingGranted()
                || !hasReadySurface,
            isScreenLockedForInput: locked,
            unlockSessionState: power.powerControlPort.unlockSessionState(),
            isSecureEventInputEnabled: power.powerControlPort.isSecureEventInputEnabled(),
            openMacPrompt: openPrompt,
            focusedRecipient: currentFocusedPasswordRecipient(),
            isPeerPaired: isPeerPaired,
            sharedWindowOwnerPID: sharedWindowOwnerPIDForPasswordFill
        )
    }

    private func currentFocusedPasswordRecipient() -> FocusedPasswordRecipient? {
        if let reader = focusedPasswordRecipientReader {
            return reader()
        }
        if enableBonjour {
            return SystemFocusedPasswordRecipientReader.current()
        }
        return nil
    }

    private var canControlAllMacApps: Bool {
        accessibilityChecker.isAccessibilityTrusted() && accessibilityChecker.canControl(.everyApp)
    }

    private func verifiedPasswordFillPeer(sessionID: UUID, on host: HostSessionArbiter) async -> SessionPeer? {
        guard isHosting,
              activeSessionID == sessionID,
              activeSessionWelcomeSent,
              let peerPublicKey = activePeerPublicKey,
              let negotiated = await host.negotiatedFeatures(for: sessionID),
              negotiated.contains(.passwordPromptFill)
        else {
            return nil
        }
        return SessionPeer(
            sessionID: sessionID,
            peerPublicKey: peerPublicKey,
            deviceName: activePeerName ?? "Paired Device"
        )
    }
}
