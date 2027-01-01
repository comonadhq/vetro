import CoreProtocol
import Foundation
import NetworkAdapters

extension WorkspaceStore {
    func runReceiveLoop(
        transport: any ClientTransportSession,
        token: UUID,
        hostName: String,
        framesBeforeWelcome: [WireFrame]
    ) async {
        for frame in framesBeforeWelcome {
            guard !Task.isCancelled, activeSessionToken == token else {
                return
            }
            await handleIncomingFrame(frame, fallbackHostName: hostName, token: token)
        }
        while !Task.isCancelled, activeSessionToken == token {
            let frame: WireFrame
            do {
                frame = try await transport.receiveFrame()
            } catch {
                if activeSessionToken == token {
                    noteSupportDetail(error)
                    await tearDownDroppedSession(
                        end: .networkFailed,
                        token: token,
                        allowAutoFailover: true
                    )
                }
                return
            }
            guard activeSessionToken == token else {
                return
            }
            await handleIncomingFrame(frame, fallbackHostName: hostName, token: token)
        }
    }

    private func handleIncomingFrame(
        _ frame: WireFrame,
        fallbackHostName: String,
        token: UUID
    ) async {
        let hadHostRemoteUpdate = supportsHostRemoteUpdate
        let action: SessionAction
        do {
            action = try sessionStateMachine.handleIncomingFrame(frame)
        } catch {
            await handleUnreadableAnswer(error, token: token)
            return
        }
        switch action {
        case let .acceptControl(message):
            await applyIncomingControl(message, fallbackHostName: fallbackHostName, token: token)
        case let .acceptMedia(.acceptVideo(packet)):
            renderVideoPacket(packet)
        case let .acceptMedia(.acceptAudio(packet)):
            handleIncomingAudioPacket(packet)
        case let .acceptMedia(.acceptBulk(frame)):
            await handleIncomingBulk(frame, token: token)
        case let .terminate(reason):
            if reason == .hostUpdating,
               hadHostRemoteUpdate,
               !faceIDLockController.shouldBlockVideoFrames {
                let target = productivity.hostUpdate.relaunchingSessionToken == token
                    ? productivity.hostUpdate.relaunchingTarget
                    : nil
                await tearDownForHostUpdateRelaunch(targetVersion: target, token: token)
            } else {
                cancelFailover()
                await tearDownDroppedSession(end: SessionEnd(reason), token: token, allowAutoFailover: false)
            }
        case .acceptInput:
            break
        }
    }

    private func applyIncomingControl(
        _ message: ControlMessage,
        fallbackHostName: String,
        token: UUID
    ) async {
        if await applyProductivityControl(message, token: token) {
            return
        }
        switch message {
        case let .welcome(welcome):
            await applyWelcomeControl(
                welcome,
                fallbackHostName: fallbackHostName,
                token: token
            )
        case let .setInputEnabled(enabled):
            await applySetInputEnabledControl(enabled)
        case .displaysUpdated, .windowList, .surfaceChanged, .onlyThisDisplayState, .blackScreens:
            await applyDisplayControl(message)
        case let .ping(timestampMs):
            await sendControlMessage(.pong(timestampMs: timestampMs))
        case let .hostWakeInfo(info):
            await handleIncomingHostWakeInfo(info, token: token)
        case let .hostAddresses(list):
            await handleIncomingAddresses(list, token: token)
        case .hostLockState, .inputBlock, .textFocus, .unlockChallenge, .unlockResult, .passwordFill,
             .biometricReconfirm, .approvalRequest, .approvalEnded:
            await applyMacAccessControl(message, token: token)
        case .menuSearchAnswer, .menuRunResult, .windows, .clipboard, .touch, .device, .pong,
             .jobState, .jobSign, .jobAnswerResult, .askState, .askReadiness, .macPrompt, .leaveField:
            await applyToolControl(message)
        case .hello, .selectDisplay, .focusWindow, .requestKeyframe, .revokeSession,
             .configureVirtualDisplay, .listWindows, .requestSurfaceSync, .clientSignInRequest,
             .clientActivity, .setAudioEnabled, .setMacCursorShown, .setClipboardSync, .clipboardPush,
             .audioState, .fileTransfer, .clipboardFromHost, .clipboardPushResult, .frontmostApp,
             .lockMac, .sleepMac, .powerActionResult, .setResourceWatch, .resourceSnapshot,
             .listCareApps, .careAppList, .requestCarePreview, .carePreview,
             .confirmCarePreview, .cancelCarePreview, .careActionResult,
             .checkHostUpdate, .hostUpdateStatus, .installHostUpdate, .cancelHostUpdate,
             .requestUnlockChallenge, .submitUnlockApproval, .searchMenuCommands, .runMenuCommand,
             .setOnlyThisDisplay, .cleanup, .openApps, .hostStatus,
             .approvalAnswer, .jobRequest, .askRequest:
            break
        }
    }

    private func applyTouchControl(_ message: ControlMessage) {
        switch message {
        case let .device(message):
            applyDeviceMessage(message)
        case let .touch(message):
            receiveTouch(message)
        case let .pong(pingTime):
            macAnswered(pingTime: pingTime)
            productivity.echo.receive(pingTime)
        default:
            break
        }
    }

    private func applyDisplayControl(_ message: ControlMessage) async {
        switch message {
        case let .displaysUpdated(displays):
            applyDisplaysUpdated(displays)
        case let .windowList(requestID, catalogRevision, windows):
            if applyWindowList(requestID: requestID, catalogRevision: catalogRevision, windows: windows) {
                await openWantedWindow()
            }
        case let .surfaceChanged(outcome):
            applySurfaceChanged(outcome)
            if outcome.surface == .unavailable(.screenRecordingDenied), firstScreen.wanted?.window != nil {
                wantedWindowDidNotOpen()
            }
            await continueArranging()
        case let .onlyThisDisplayState(isOn):
            deviceDisplay.isOnly = isOn
        case let .blackScreens(message):
            handleIncomingBlackScreens(message)
        default:
            break
        }
    }

    private func applyToolControl(_ message: ControlMessage) async {
        switch message {
        case let .windows(message): await handleIncomingWindows(message)
        case let .clipboard(message): handleIncomingClipboard(message)
        case .touch, .device, .pong: applyTouchControl(message)
        default: applyMacAppControl(message)
        }
    }

    private func applyMacAccessControl(_ message: ControlMessage, token: UUID) async {
        switch message {
        case let .hostLockState(state):
            handleIncomingHostLockState(state, token: token)
            await askAgainForWantedWindow()
        case let .inputBlock(reason):
            let hadNoPicture = screenState.reportedBlock == .screenRecordingMissing
            handleIncomingInputBlock(reason)
            await askAgainForWantedWindow()
            if hadNoPicture, reason == nil {
                askForRecentWindowsSoon()
            }
        case let .textFocus(focus):
            handleIncomingTextFocus(focus)
        case let .unlockChallenge(challenge):
            await handleIncomingUnlockChallenge(challenge, token: token)
        case let .unlockResult(result):
            await handleIncomingUnlockResult(result, token: token)
        case let .passwordFill(fillMessage):
            await handleIncomingPasswordFill(fillMessage, token: token)
        case let .biometricReconfirm(reconfirmMessage):
            await handleIncomingBiometricReconfirm(reconfirmMessage, token: token)
        case .approvalRequest, .approvalEnded:
            applyApprovalControl(message)
        default:
            break
        }
    }

    private func applyProductivityControl(_ message: ControlMessage, token: UUID) async -> Bool {
        switch message {
        case let .audioState(state):
            handleIncomingAudioState(state)
            return true
        case let .fileTransfer(status):
            await handleIncomingFileTransferStatus(status)
            return true
        case let .clipboardFromHost(generation, revision, text):
            handleIncomingClipboardFromHost(generation: generation, revision: revision, text: text)
            return true
        case let .clipboardPushResult(requestID, result):
            handleIncomingClipboardPushResult(requestID: requestID, result: result)
            return true
        case let .frontmostApp(bundleID):
            handleIncomingFrontmostApp(bundleID)
            return true
        case let .powerActionResult(result):
            handleIncomingPowerActionResult(result, token: token)
            return true
        case let .resourceSnapshot(snapshot):
            await handleIncomingResourceSnapshot(snapshot)
            return true
        case let .hostUpdateStatus(payload):
            handleIncomingHostUpdateStatus(payload, token: token)
            return true
        default:
            return await applyCareControl(message)
        }
    }

    private func applyWelcomeControl(
        _ welcome: WelcomePayload,
        fallbackHostName: String,
        token: UUID
    ) async {
        guard await validateWelcomeActivation(token: token) else {
            return
        }
        try? sessionStateMachine.setInputEnabled(welcome.inputEnabled)
        resetMacHandoff()
        activeDisplayID = welcome.displays.first?.id
        let isNewSession = activeConnectToken == token
        if isNewSession {
            supportDetail = nil
            activeConnectToken = nil
            pendingConnectAttempt = nil
            if operationState == .connecting {
                operationState = .idle
            }
        }
        clearInFlightSurfaceLaunchToken(ifMatching: token)
        leaveEarlierMac()
        connectionState = .connected(
            hostName: welcome.hostName.isEmpty ? fallbackHostName : welcome.hostName,
            displays: welcome.displays,
            hostInputEnabled: welcome.inputEnabled
        )
        expectAlertedRequest()
        if let activeHex = activeConnectedHostPublicKeyHex {
            recordWidgetHostPowerState(forHostPublicKeyHex: activeHex, powerState: .awake)
        }
        _ = keyboardForwarder.releaseAllHeldKeysWithoutPausing()
        if !welcome.inputEnabled {
            cancelDictationSynchronously(reason: .viewOnly)
            await releaseHeldInputsWithoutPause()
        }
        loadSetupOfTheMac()
        await sendInitialProductivityStateOnWelcome()
        await migrateLegacyBiometricBindingIfNeeded()
        guard activeSessionToken == token else {
            return
        }
        await openWantedPlace(token: token)
        askForRecentWindowsSoon()
        await askForOneResourceSample()
        await openRequestedCleanup()
        await requestMacIcon(token: token)
    }

    func leaveEarlierMac() {
        productivity.returnMac = nil
        if let hostKey = activeConnectedHostPublicKeyHex {
            firstScreen.refusals.remove(hostKey)
        }
        forgetSavedFileOfAnotherMac()
    }

    func loadSetupOfTheMac(keepsView: Bool = false) {
        guard !keepsView else {
            loadDeviceDisplayChoice()
            return
        }
        keyboardFollow.follow = KeyboardFollow()
        startScreen()
        loadShortcutKeys()
        loadDeviceDisplayChoice()
        startPracticeIfNeeded()
        nameTrackpadIfNew()
    }

    private func validateWelcomeActivation(token: UUID) async -> Bool {
        guard activeSessionToken == token else {
            return false
        }
        let isPendingActivation = activeConnectToken == token || !connectionState.isConnected
        guard isPendingActivation else {
            return true
        }
        let hasMatchingConnectToken = activeConnectToken == token
        let surfaceActivationAllowed: Bool = if let bound = inFlightSurfaceLaunchToken {
            bound.token == token
                && surfaceLaunchCoordinator.canActivateAwaitingWelcome(
                    sequence: bound.sequence,
                    cancelEpoch: bound.cancelEpoch
                )
        } else {
            true
        }
        let canActivateInScene = isSceneActive && !faceIDLockController.shouldBlockVideoFrames
        guard hasMatchingConnectToken, surfaceActivationAllowed, canActivateInScene else {
            clearInFlightSurfaceLaunchToken(ifMatching: token)
            if activeConnectToken == token {
                let stoppedMac = surfaceActivationAllowed ? pendingConnectAttempt?.hostName : nil
                await cancelPendingConnect(
                    token: token,
                    reason: "Cancelled Session activation while inactive or locked."
                )
                if let stoppedMac {
                    lastErrorMessage = connectStoppedMessage(stoppedMac)
                }
            } else if activeSessionToken == token {
                await disconnect(reason: "Cancelled stale Session activation.")
            }
            return false
        }
        return true
    }

    private func applySetInputEnabledControl(_ enabled: Bool) async {
        if case let .connected(hostName, displays, _) = connectionState {
            connectionState = .connected(
                hostName: hostName,
                displays: displays,
                hostInputEnabled: enabled
            )
        }
        if enabled {
            performPendingAlertActionIfReady()
            return
        }
        cancelDictationSynchronously(reason: .viewOnly)
        pauseMicrophoneIfHidden()
        cancelPendingMacUnlockFlow(clearNotice: false)
        cancelPendingPasswordFillFlow(clearNotice: false)
        closeManualPasswordInput()
        clearCareStateForLockOrPolicy()
        forgetCleanup()
        clearHostUpdateAwaitingFlagsForViewOnly()
        await releaseHeldInputsWithoutPause()
    }
}
