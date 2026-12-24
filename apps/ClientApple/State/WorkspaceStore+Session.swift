import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

struct PendingConnectAttempt: Equatable, Sendable {
    let token: UUID
    let hostName: String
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
        let canProceed = operationState == .idle || (replacePendingConnect && operationState == .connecting)
        guard canProceed else {
            throw ClientPairingError.transportFailed("Another pairing or connection attempt is already in progress.")
        }
        let routeSelection = InitialRouteSelectionSnapshot(
            preferRemoteOverLocalNetwork: preferRemoteOverLocalNetwork,
            discoveredHosts: discoveredHosts
        )
        try validatePreDialTierAccess(
            record: record,
            preferredRoute: preferredRoute,
            routeSelection: routeSelection
        )
        cancelFailover()
        cancelPendingWake()
        let token = connectToken
        operationState = .connecting
        activeConnectToken = token
        pendingConnectAttempt = PendingConnectAttempt(token: token, hostName: record.hostName)
        var handedOffToReceiveLoop = false
        defer {
            if !handedOffToReceiveLoop, activeConnectToken == token {
                activeConnectToken = nil
                pendingConnectAttempt = nil
                if operationState == .connecting {
                    operationState = .idle
                }
            }
        }
        await performDisconnect(
            reason: "switching host",
            clearConnectingOperation: false,
            waitForHostPublicKeyHex: record.publicKeyHex
        )
        guard activeConnectToken == token else {
            return
        }
        let prepared = try preparePendingConnection(for: record, token: token)
        let openRequest = TransportOpenRequest(
            transport: prepared.transport,
            record: record,
            hostKey: prepared.hostKey,
            preferredRoute: preferredRoute,
            routeSelection: routeSelection,
            token: token
        )
        handedOffToReceiveLoop = try await dialAndFinishConnection(openRequest)
    }

    private func dialAndFinishConnection(_ request: TransportOpenRequest) async throws -> Bool {
        let handshakeResult: (sas: String, route: TransportRoute)
        do {
            handshakeResult = try await openTransportConnection(request)
        } catch {
            let wasCurrentAttempt = await handleConnectFailure(
                error,
                transport: request.transport,
                token: request.token
            )
            guard wasCurrentAttempt else {
                return false
            }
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
        return try await finishDialedConnection(draft)
    }

    private func finishDialedConnection(_ draft: ConnectedSessionDraft) async throws -> Bool {
        try await enforcePostDialEntitlement(
            record: draft.record,
            route: draft.route,
            transport: draft.transport,
            token: draft.token
        )
        guard activeSessionToken == draft.token, activeConnectToken == draft.token else {
            return false
        }
        return try await activateConnectedSession(draft)
    }

    private func activateConnectedSession(_ draft: ConnectedSessionDraft) async throws -> Bool {
        let persisted = await (try? hostStore.updateLastConnected(
            publicKeyHex: draft.record.publicKeyHex,
            unixSeconds: clock()
        )) ?? false
        await loadPairedHosts()
        await syncWidgetSnapshotsSerialized()
        let draftAccess = access(to: draft.record, over: draft.route)
        let isCurrentAttempt = activeSessionToken == draft.token && activeConnectToken == draft.token
        let canActivateInScene = isSceneActive && !faceIDLockController.shouldBlockVideoFrames
        guard persisted, draftAccess == .allowed, isCurrentAttempt, canActivateInScene else {
            try await rollbackRejectedConnectedSession(draft, access: draftAccess)
            return false
        }

        var nextMachine = SessionStateMachine(
            role: .client,
            requiresNegotiation: true,
            localFeatures: localProtocolFeatures
        )
        try nextMachine.completeHandshake(peerID: draft.record.publicKeyHex, inputEnabled: false)
        sessionStateMachine = nextMachine
        resetDisplayFocusStateForSessionEnd(preserveVirtualDisplayForFailover: false)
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
            try? await rollbackRejectedConnectedSession(draft, access: draftAccess)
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

    private func rollbackRejectedConnectedSession(
        _ draft: ConnectedSessionDraft,
        access draftAccess: RouteAccess
    ) async throws {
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
        guard activeSessionToken == draft.token, activeConnectToken == draft.token else {
            return
        }
        if case let .needsPersonal(denial) = draftAccess {
            presentRouteDenial(denial)
        }
        activeSessionToken = UUID()
        activeConnectToken = nil
        clearInFlightSurfaceLaunchToken(ifMatching: draft.token)
        pendingConnectAttempt = nil
        if operationState == .connecting {
            operationState = .idle
        }
        activeTransport = nil
        activeConnectedHostPublicKeyHex = nil
        activeTransportRoute = nil
        activeHostAccessLevel = .fullControl
        connectionState = .disconnected
        if case let .needsPersonal(denial) = draftAccess {
            throw ClientPairingError.routeNeedsPersonal(denial)
        }
    }

    func disconnect(reason: String) async {
        cancelFailover()
        await performDisconnect(reason: reason, clearConnectingOperation: true)
    }

    func cancelPendingConnect(token: UUID, reason: String = "Cancelled connection attempt.") async {
        guard let teardownTask = cancelPendingConnectSynchronously(token: token, reason: reason) else {
            return
        }
        await teardownTask.value
    }

    private func performDisconnect(
        reason: String,
        clearConnectingOperation: Bool,
        waitForHostPublicKeyHex: String? = nil
    ) async {
        let token = activeSessionToken
        cancelPendingMacUnlockFlow(clearNotice: true)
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
        if let drainTask {
            await drainTask.value
        }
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
        resetClientProductivitySynchronouslyForSessionEnd()
        resetDisplayFocusStateForSessionEnd(preserveVirtualDisplayForFailover: false)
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
        activeHostAccessLevel = .fullControl
    }

    func resetLocalInputStateForSessionEnd() {
        resetScrollTrackingForBlockedInput()
        _ = keyboardForwarder.pauseAndReleaseAll(reason: .sessionDisconnected)
        _ = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        _ = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState)
        _ = physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState)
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
        reason: LocalizedStringResource,
        token: UUID,
        allowAutoFailover: Bool,
        preserveVirtualDisplayForFailover: Bool? = nil,
        isHostUpdateRelaunch: Bool = false,
        hostUpdateReconnectTarget: HostUpdateVersionInfo? = nil
    ) async {
        guard activeSessionToken == token else {
            return
        }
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
        let existing = activeTransport
        activeTransport = nil
        resetDroppedSessionRuntimeState(
            token: token,
            reason: reason,
            relaunchInProgress: relaunchInProgress,
            preserveVirtualDisplay: preserveVirtualDisplayForFailover ?? effectiveAllowAutoFailover
        )
        let postDropContext = DroppedSessionReconnectContext(
            reason: reason,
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
        resetClientProductivitySynchronouslyForSessionEnd()
        let teardownTask = enqueueSerializedTransportTeardown(
            transport: existing,
            hostPublicKeyHex: droppedHostKey,
            expectedSessionToken: postDropContext.postTearDownToken
        )
        await teardownTask.value
        schedulePostDropReconnectIfNeeded(postDropContext)
    }

    private func resetDroppedSessionRuntimeState(
        token: UUID,
        reason: LocalizedStringResource,
        relaunchInProgress: Bool,
        preserveVirtualDisplay: Bool
    ) {
        resetLocalInputStateForSessionEnd()
        activeSessionToken = UUID()
        if activeConnectToken == token {
            activeConnectToken = nil
            pendingConnectAttempt = nil
            if operationState == .connecting {
                operationState = .idle
            }
        }
        clearInFlightSurfaceLaunchToken(ifMatching: token)
        sendQueueTail?.cancel()
        sendQueueTail = nil
        resetDispatchedInputTracking()
        receiveLoopTask = nil
        sessionStateMachine.close(reason: String(localized: reason))
        resetMacUnlockStateForSessionEnd()
        resetDisplayFocusStateForSessionEnd(preserveVirtualDisplayForFailover: preserveVirtualDisplay)
        videoRenderer.resetForNewSession()
        connectionState = .disconnected
        clearConnectedSessionMetadata()
        lastErrorMessage = relaunchInProgress ? nil : reason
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
                beginAutomaticFailover(for: record, reason: context.reason)
            }
        } else if context.shouldStartHostUpdateReconnect, failoverGeneration == context.expectedGeneration {
            pendingHostUpdateReconnect = nil
        }
    }

    func makeNegotiatedFailoverStateMachine(
        peerID: String,
        welcome: FailoverWelcomePayload
    ) throws(ProtocolError) -> SessionStateMachine {
        var nextMachine = SessionStateMachine(
            role: .client,
            requiresNegotiation: false,
            localFeatures: localProtocolFeatures
        )
        try nextMachine.completeHandshake(peerID: peerID, inputEnabled: welcome.inputEnabled)
        let payload = try ControlMessage.welcome(
            WelcomePayload(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: welcome.hostName,
                displays: welcome.displays,
                inputEnabled: welcome.inputEnabled,
                features: welcome.features
            )
        ).encode()
        _ = try nextMachine.handleIncomingFrame(WireFrame(channel: .control, payload: payload))
        return nextMachine
    }
}

private struct DroppedSessionReconnectContext {
    let reason: LocalizedStringResource
    let wasConnected: Bool
    let relaunchInProgress: Bool
    let relaunchTarget: HostUpdateVersionInfo?
    let effectiveAllowAutoFailover: Bool
    let droppedHostRecord: PairedHostRecord?
    let expectedGeneration: UInt64
    let postTearDownToken: UUID
    let shouldStartHostUpdateReconnect: Bool
}
