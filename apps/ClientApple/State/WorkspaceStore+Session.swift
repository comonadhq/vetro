import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

struct ClosingDroppedSession {
    let token: UUID
    let hostPublicKeyHex: String?
}

struct PendingTransportTeardown {
    let generation: UInt64
    let task: Task<Void, Never>
}

private struct ConnectedSessionDraft {
    let record: PairedHostRecord
    let transport: any ClientTransportSession
    let token: UUID
    let sas: String
    let route: TransportRoute
}

extension WorkspaceStore {
    func connect(
        to record: PairedHostRecord,
        preferredRoute: TransportRoute? = nil,
        replacePendingConnect: Bool = false,
        connectToken: UUID = UUID()
    ) async throws {
        guard !isWaitingForNetwork(of: record) else {
            firstScreen.chosenMac = record.publicKeyHex
            return
        }
        let canProceed = operationState == .idle || (replacePendingConnect && operationState == .connecting)
        guard canProceed else { throw ClientPairingError.busyWithAnotherConnection }
        cancelFailover()
        cancelPendingWake()
        let token = connectToken
        forgetOlderLaunch(keeping: token)
        startAttempt(to: record, preferredRoute: preferredRoute, token: token)
        var handedOffToReceiveLoop = false
        defer {
            if !handedOffToReceiveLoop, activeConnectToken == token {
                activeConnectToken = nil
                pendingConnectAttempt = nil
                if operationState == .connecting { operationState = .idle }
            }
        }
        let hasPlan = await hasPlanToStart { activeConnectToken == token }
        guard activeConnectToken == token else { return }
        guard hasPlan else {
            rememberMacAfterPlan(record, token: token)
            throw ClientPairingError.needsPlan
        }
        pendingConnectAttempt?.hasPlan = true
        noteReturnMac()
        let routeSelection = InitialRouteSelectionSnapshot(
            preferRemoteOverLocalNetwork: preferRemoteOverLocalNetwork,
            discoveredHosts: discoveredHosts
        )
        await performDisconnect(
            reason: "switching host",
            clearConnectingOperation: false,
            waitForHostPublicKeyHex: record.publicKeyHex
        )
        guard activeConnectToken == token else { return }
        let prepared = try preparePendingConnection(for: record, token: token)
        let openRequest = TransportOpenRequest(
            transport: prepared.transport,
            record: record,
            identityKey: prepared.identityKey,
            hostKey: prepared.hostKey,
            preferredRoute: preferredRoute,
            routeSelection: routeSelection,
            token: token
        )
        handedOffToReceiveLoop = try await dialAndFinishConnection(openRequest)
    }

    private func forgetOlderLaunch(keeping token: UUID) {
        guard inFlightSurfaceLaunchToken?.token != token else { return }
        productivity.requestedCleanupHostID = nil
        if let launch = inFlightSurfaceLaunchToken {
            clearInFlightSurfaceLaunchToken(ifMatching: launch.token)
        }
    }

    private func dialAndFinishConnection(_ request: TransportOpenRequest) async throws -> Bool {
        let handshakeResult: (sas: String, route: TransportRoute)
        let startedWithNetwork = hasNetwork
        do {
            handshakeResult = try await openTransportConnection(request)
        } catch {
            let wasCurrentAttempt = await handleConnectFailure(
                error,
                transport: request.transport,
                token: request.token,
                startedWithNetwork: startedWithNetwork
            )
            guard wasCurrentAttempt else { return false }
            throw error
        }

        guard activeSessionToken == request.token, activeConnectToken == request.token else {
            await request.transport.close()
            return false
        }
        let draft = ConnectedSessionDraft(
            record: request.record,
            transport: request.transport,
            token: request.token,
            sas: handshakeResult.sas,
            route: handshakeResult.route
        )
        return try await activateConnectedSession(draft)
    }

    private func activateConnectedSession(_ draft: ConnectedSessionDraft) async throws -> Bool {
        let persisted = await (try? hostStore.updateLastConnected(
            publicKeyHex: draft.record.publicKeyHex,
            unixSeconds: clock()
        )) ?? false
        await loadPairedHosts()
        await syncWidgetSnapshotsSerialized()
        let isCurrentAttempt = activeSessionToken == draft.token && activeConnectToken == draft.token
        let canActivateInScene = isSceneActive && !faceIDLockController.shouldBlockVideoFrames
        guard persisted, isCurrentAttempt, canActivateInScene else {
            await rollbackRejectedConnectedSession(draft, isSaved: persisted)
            return false
        }

        var nextMachine = SessionStateMachine(
            role: .client,
            requiresNegotiation: true,
            localFeatures: localProtocolFeatures
        )
        try nextMachine.completeHandshake(peerID: draft.record.publicKeyHex, inputEnabled: false)
        sessionStateMachine = nextMachine
        resetDisplayFocusStateForSessionEnd()
        keyboardFollow.follow = KeyboardFollow()
        resetDispatchedInputTracking()
        activeTransportRoute = draft.route
        activeShortAuthenticationString = draft.sas
        isResponderFocused = true
        if isWorkspaceFocused {
            keyboardForwarder.resumeForwarding()
        } else {
            _ = keyboardForwarder.pauseAndReleaseAll(reason: isModalPresented ? .modalPresented : .sceneInactive)
        }

        await sendControlMessage(
            .hello(
                HelloPayload(
                    protocolVersion: ControlMessage.currentProtocolVersion,
                    deviceName: clientDeviceName,
                    supportsHEVC: true,
                    features: localProtocolFeatures
                )
            )
        )
        guard activeSessionToken == draft.token,
              activeConnectToken == draft.token,
              isSceneActive,
              !faceIDLockController.shouldBlockVideoFrames
        else {
            await rollbackRejectedConnectedSession(draft)
            return false
        }

        receiveLoopTask = Task { @MainActor [weak self] in
            await self?.runReceiveLoop(
                transport: draft.transport,
                token: draft.token,
                hostName: draft.record.hostName,
                framesBeforeWelcome: []
            )
        }
        return true
    }

    private func rollbackRejectedConnectedSession(_ draft: ConnectedSessionDraft, isSaved: Bool = true) async {
        guard activeSessionToken == draft.token, activeConnectToken == draft.token else {
            await draft.transport.close()
            return
        }
        activeTransport = nil
        let teardownTask = enqueueSerializedTransportTeardown(
            transport: draft.transport,
            hostPublicKeyHex: draft.record.publicKeyHex,
            expectedSessionToken: nil
        )
        await teardownTask.value
        guard activeSessionToken == draft.token, activeConnectToken == draft.token else { return }
        activeSessionToken = UUID()
        activeConnectToken = nil
        dropWantedPlace(of: draft.token)
        clearInFlightSurfaceLaunchToken(ifMatching: draft.token)
        pendingConnectAttempt = nil
        if operationState == .connecting { operationState = .idle }
        activeTransport = nil
        activeConnectedHostPublicKeyHex = nil
        activeTransportRoute = nil
        connectionState = .disconnected
        lastErrorMessage = isSaved
            ? connectStoppedMessage(draft.record.hostName)
            : connectNotSavedMessage(draft.record.hostName)
    }

    func disconnect(reason: String) async {
        productivity.returnMac = nil
        cancelFailover()
        await performDisconnect(reason: reason, clearConnectingOperation: true)
    }

    func cancelPendingConnect(token: UUID, reason: String = "Cancelled connection attempt.") async {
        guard let teardownTask = cancelPendingConnectSynchronously(token: token, reason: reason) else { return }
        await teardownTask.value
    }

    private func performDisconnect(
        reason: String,
        clearConnectingOperation: Bool,
        waitForHostPublicKeyHex: String? = nil
    ) async {
        let token = activeSessionToken
        dropWantedPlace(of: token)
        noteSessionEnd(isActiveMacAsleep ? .macSleeps : .closed)
        cancelPendingMacUnlockFlow(clearNotice: true)
        cancelPendingPasswordFillFlow(clearNotice: true)
        resetBiometricReconfirmStateForSessionEnd()
        closeManualPasswordInput()
        stopApprovalCheck()
        let hasEstablishedSession: Bool = if case .active = sessionStateMachine.phase {
            sessionStateMachine.isNegotiated
        } else {
            false
        }
        let drainTask: Task<Void, Never>?
        if hasEstablishedSession {
            drainTask = enqueueReleaseHeldInputsAndDrag(reason: .sessionDisconnected) ?? sendQueueTail
        } else {
            resetLocalInputStateForSessionEnd()
            drainTask = nil
        }
        connectionState = .disconnected
        clearInFlightSurfaceLaunchToken(ifMatching: token)
        if clearConnectingOperation, operationState == .connecting {
            activeConnectToken = nil
            pendingConnectAttempt = nil
            operationState = .idle
        }
        activeConnectDialTask?.cancel()
        activeConnectDialTask = nil
        if let drainTask { await drainTask.value }
        if activeSessionToken == token,
           let teardownTask = retireActiveSessionSynchronously(reason: reason) {
            await teardownTask.value
        }
        if let waitForHostPublicKeyHex,
           let pending = pendingTransportTeardownsByHost[waitForHostPublicKeyHex] {
            await pending.task.value
        }
    }

    func retireActiveSessionSynchronously(reason: String) -> Task<Void, Never>? {
        activeSessionToken = UUID()
        let teardownSessionToken = activeSessionToken
        sendQueueTail?.cancel()
        sendQueueTail = nil
        resetDispatchedInputTracking()
        receiveLoopTask?.cancel()
        receiveLoopTask = nil
        let transportToClose = activeTransport
        let closedHostKey = activeConnectedHostPublicKeyHex
        activeTransport = nil
        sessionStateMachine.close(reason: reason)
        resetMacUnlockStateForSessionEnd()
        resetPasswordFillStateForSessionEnd()
        resetBiometricReconfirmStateForSessionEnd()
        closeManualPasswordInput()
        endAnswersOfSession(isNews: false)
        resetClientProductivitySynchronouslyForSessionEnd()
        resetDisplayFocusStateForSessionEnd()
        videoRenderer.resetForNewSession()
        cursorState.resetCueAndDrag()
        clearConnectedSessionMetadata()
        if let transportToClose {
            return enqueueSerializedTransportTeardown(
                transport: transportToClose,
                hostPublicKeyHex: closedHostKey,
                expectedSessionToken: teardownSessionToken
            )
        }
        return Task { @MainActor [weak self] in
            await self?.cancelClientFileDropForSessionEnd(expectedSessionToken: teardownSessionToken)
        }
    }

    private func clearConnectedSessionMetadata() {
        activeDisplayID = nil
        activeShortAuthenticationString = nil
        activeConnectedHostPublicKeyHex = nil
        activeTransportRoute = nil
    }

    func resetLocalInputStateForSessionEnd() {
        resetScrollTrackingForBlockedInput()
        _ = keyboardForwarder.pauseAndReleaseAll(reason: .sessionDisconnected)
        _ = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        _ = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState)
        _ = physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState)
        _ = cancelDeviceTouches()
    }

    func enqueueSerializedTransportTeardown(
        transport: (any ClientTransportSession)?,
        hostPublicKeyHex: String?,
        expectedSessionToken: UUID?
    ) -> Task<Void, Never> {
        let hostKey = hostPublicKeyHex ?? ""
        let previousTeardown = pendingTransportTeardownsByHost[hostKey]?.task
        pendingTransportTeardownGeneration &+= 1
        let generation = pendingTransportTeardownGeneration
        let nextTeardown = Task { @MainActor [weak self] in
            await previousTeardown?.value
            if let expectedSessionToken {
                await self?.cancelClientFileDropForSessionEnd(expectedSessionToken: expectedSessionToken)
            }
            await transport?.close()
            if let self, self.pendingTransportTeardownsByHost[hostKey]?.generation == generation {
                self.pendingTransportTeardownsByHost[hostKey] = nil
            }
        }
        pendingTransportTeardownsByHost[hostKey] = PendingTransportTeardown(
            generation: generation,
            task: nextTeardown
        )
        return nextTeardown
    }

    func tearDownDroppedSession(
        end: SessionEnd,
        token: UUID,
        allowAutoFailover: Bool,
        isHostUpdateRelaunch: Bool = false,
        hostUpdateReconnectTarget: HostUpdateVersionInfo? = nil
    ) async {
        guard activeSessionToken == token else { return }
        let wasConnected = connectionState.isConnected
        let relaunchInProgress = isHostUpdateRelaunch || productivity.hostUpdate.relaunchingSessionToken == token
        let relaunchTarget = hostUpdateReconnectTarget
            ??
            (productivity.hostUpdate.relaunchingSessionToken == token ? productivity.hostUpdate
                .relaunchingTarget : nil)
        let suppressAutoFailoverForSleep = productivity.suppressAutoFailoverForSleepToken == token
        let effectiveAllowAutoFailover = allowAutoFailover && !suppressAutoFailoverForSleep
        let droppedHostKey = activeConnectedHostPublicKeyHex
        let droppedHostRecord = droppedHostKey.flatMap { key in
            pairedHosts.first { $0.publicKeyHex == key }
        }
        let endedSession = EndedSession(
            end: relaunchInProgress ? .macAppUpdates
                : suppressAutoFailoverForSleep && end == .networkFailed ? .macSlept : end,
            macName: droppedHostRecord?.hostName ?? macDisplayName,
            hostPublicKeyHex: droppedHostKey
        )
        noteEndByTheMac(endedSession)
        let existing = activeTransport
        activeTransport = nil
        holdPlace(of: droppedHostRecord, reconnects: effectiveAllowAutoFailover && wasConnected)
        resetDroppedSessionRuntimeState(token: token, endedSession: endedSession)
        let postDropContext = DroppedSessionReconnectContext(
            endedSession: endedSession,
            wasConnected: wasConnected,
            relaunchInProgress: relaunchInProgress,
            relaunchTarget: relaunchTarget,
            effectiveAllowAutoFailover: effectiveAllowAutoFailover,
            droppedHostRecord: droppedHostRecord,
            expectedGeneration: failoverGeneration,
            postTearDownToken: activeSessionToken,
            shouldStartHostUpdateReconnect: relaunchInProgress
                && effectiveAllowAutoFailover
                && wasConnected
                && droppedHostRecord != nil
                && isSceneActive
                && !faceIDLockController.shouldBlockVideoFrames
        )
        if postDropContext.shouldStartHostUpdateReconnect {
            pendingHostUpdateReconnect = PendingHostUpdateReconnect(targetVersion: relaunchTarget)
        }
        self.endedSession = postDropContext.willReconnect ? nil : endedSession
        resetClientProductivitySynchronouslyForSessionEnd()
        let teardownTask = enqueueSerializedTransportTeardown(
            transport: existing,
            hostPublicKeyHex: droppedHostKey,
            expectedSessionToken: postDropContext.postTearDownToken
        )
        closingDroppedSession = ClosingDroppedSession(
            token: postDropContext.postTearDownToken,
            hostPublicKeyHex: droppedHostKey
        )
        await teardownTask.value
        if closingDroppedSession?.token == postDropContext.postTearDownToken {
            closingDroppedSession = nil
        }
        schedulePostDropReconnectIfNeeded(postDropContext)
    }

    private func resetDroppedSessionRuntimeState(token: UUID, endedSession: EndedSession) {
        resetLocalInputStateForSessionEnd()
        activeSessionToken = UUID()
        moveWantedPlace(from: token, to: activeSessionToken)
        if activeConnectToken == token {
            activeConnectToken = nil
            pendingConnectAttempt = nil
            if operationState == .connecting { operationState = .idle }
        }
        clearInFlightSurfaceLaunchToken(ifMatching: token)
        sendQueueTail?.cancel()
        sendQueueTail = nil
        resetDispatchedInputTracking()
        receiveLoopTask = nil
        sessionStateMachine.close(reason: String(localized: endedSession.end.message(macName: endedSession.macName)))
        resetMacUnlockStateForSessionEnd()
        resetPasswordFillStateForSessionEnd()
        resetBiometricReconfirmStateForSessionEnd()
        closeManualPasswordInput()
        endAnswersOfSession(isNews: true)
        resetDisplayFocusStateForSessionEnd()
        videoRenderer.resetForNewSession()
        connectionState = .disconnected
        clearConnectedSessionMetadata()
        lastErrorMessage = nil
    }

    private func schedulePostDropReconnectIfNeeded(_ context: DroppedSessionReconnectContext) {
        let stillValid = failoverGeneration == context.expectedGeneration
            && activeSessionToken == context.postTearDownToken
        if stillValid, activeConnectToken == nil, !connectionState.isConnected,
           context.effectiveAllowAutoFailover, context.wasConnected, let record = context.droppedHostRecord {
            if context.relaunchInProgress {
                if context.shouldStartHostUpdateReconnect, pendingHostUpdateReconnect != nil, isSceneActive {
                    beginPostHostUpdateReconnect(for: record, targetVersion: context.relaunchTarget)
                }
            } else {
                beginAutomaticFailover(for: record)
            }
        } else if context.shouldStartHostUpdateReconnect, failoverGeneration == context.expectedGeneration {
            pendingHostUpdateReconnect = nil
        }
        showEndIfNothingFollows(context)
    }

    private func showEndIfNothingFollows(_ context: DroppedSessionReconnectContext) {
        if failoverStatus == .idle {
            releasePlace()
            dropWantedPlace(of: context.postTearDownToken)
        }
        guard activeSessionToken == context.postTearDownToken,
              activeConnectToken == nil,
              failoverStatus == .idle,
              lastErrorMessage == nil,
              endedSession == nil
        else { return }
        endedSession = context.endedSession
    }
}

private struct DroppedSessionReconnectContext {
    let endedSession: EndedSession
    let wasConnected: Bool
    let relaunchInProgress: Bool
    let relaunchTarget: HostUpdateVersionInfo?
    let effectiveAllowAutoFailover: Bool
    let droppedHostRecord: PairedHostRecord?
    let expectedGeneration: UInt64
    let postTearDownToken: UUID
    let shouldStartHostUpdateReconnect: Bool

    var willReconnect: Bool {
        guard effectiveAllowAutoFailover, wasConnected, droppedHostRecord != nil else { return false }
        return !relaunchInProgress || shouldStartHostUpdateReconnect
    }
}
