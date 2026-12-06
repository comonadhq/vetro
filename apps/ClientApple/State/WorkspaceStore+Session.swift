import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

private enum OutboundFrameEntry {
    case control(WireFrame, onResult: (@MainActor (Bool) -> Void)?)
    case ordinaryInput(InputEvent, WireFrame, surfaceRevision: UInt64, scrollTag: ScrollDispatchTag = .none)
    case releaseInput(InputEvent, surfaceRevision: UInt64)
}

private struct ConnectedSessionDraft {
    let record: PairedHostRecord
    let transport: any ClientTransportSession
    let token: UUID
    let sas: String
    let route: TransportRoute
}

extension WorkspaceStore {
    func connect(to record: PairedHostRecord, preferredRoute: TransportRoute? = nil) async throws {
        guard operationState == .idle else {
            throw ClientPairingError.transportFailed("Another pairing or connection attempt is already in progress.")
        }
        cancelFailover()
        let token = UUID()
        operationState = .connecting
        activeConnectToken = token
        var handedOffToReceiveLoop = false
        defer {
            if !handedOffToReceiveLoop, activeConnectToken == token {
                activeConnectToken = nil
                if operationState == .connecting {
                    operationState = .idle
                }
            }
        }
        try await validatePreDialTierAccess(record: record, preferredRoute: preferredRoute)
        guard activeConnectToken == token else {
            return
        }
        await performDisconnect(reason: "switching host", clearConnectingOperation: false)
        guard activeConnectToken == token else {
            return
        }
        let prepared = try preparePendingConnection(for: record, token: token)
        let handshakeResult: (sas: String, route: TransportRoute)
        do {
            handshakeResult = try await openTransportConnection(
                transport: prepared.transport,
                record: record,
                hostKey: prepared.hostKey,
                preferredRoute: preferredRoute,
                token: token
            )
        } catch {
            await handleConnectFailure(error, transport: prepared.transport, token: token)
            guard activeSessionToken == token, activeConnectToken == token else {
                return
            }
            throw error
        }

        guard activeSessionToken == token, activeConnectToken == token else {
            await prepared.transport.close()
            return
        }
        try await enforcePostDialEntitlement(
            record: record,
            route: handshakeResult.route,
            transport: prepared.transport,
            token: token
        )
        let draft = ConnectedSessionDraft(
            record: record,
            transport: prepared.transport,
            token: token,
            sas: handshakeResult.sas,
            route: handshakeResult.route
        )
        handedOffToReceiveLoop = try await activateConnectedSession(draft)
    }

    private func preparePendingConnection(
        for record: PairedHostRecord,
        token: UUID
    ) throws -> (transport: TailnetPathTransportSession, hostKey: NoisePublicKey) {
        let identity = try identityStore.loadOrCreateStaticKey()
        let hostKey = try record.noisePublicKey()
        let transport = TailnetPathTransportSession(base: transportFactory(identity.key), dials: makeTailnetDials())
        lastErrorMessage = nil
        activeConnectedHostPublicKeyHex = record.publicKeyHex
        activeHostAccessLevel = accessLevel(for: record)
        activeTransportRoute = nil
        connectionState = .connecting(hostName: record.hostName)
        activeSessionToken = token
        activeTransport = transport
        videoRenderer.resetForNewSession()
        return (transport, hostKey)
    }

    private func activateConnectedSession(_ draft: ConnectedSessionDraft) async throws -> Bool {
        let persisted = await (try? hostStore.updateLastConnected(
            publicKeyHex: draft.record.publicKeyHex,
            unixSeconds: clock()
        )) ?? false
        await loadPairedHosts()
        let draftAccess = access(to: draft.record, over: draft.route)
        guard persisted, draftAccess == .allowed, activeSessionToken == draft.token else {
            await draft.transport.close()
            if case let .needsPersonal(denial) = draftAccess {
                presentRouteDenial(denial)
            }
            if activeSessionToken == draft.token {
                activeSessionToken = UUID()
                activeTransport = nil
                activeConnectedHostPublicKeyHex = nil
                activeTransportRoute = nil
                activeHostAccessLevel = .fullControl
                connectionState = .disconnected
            }
            if case let .needsPersonal(denial) = draftAccess {
                throw ClientPairingError.routeNeedsPersonal(denial)
            }
            return false
        }

        var nextMachine = SessionStateMachine(role: .client, requiresNegotiation: true)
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
                protocolVersion: ControlMessage.currentProtocolVersion,
                deviceName: clientDeviceName,
                supportsHEVC: true
            )
        )
        guard activeSessionToken == draft.token else {
            await draft.transport.close()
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

    func disconnect(reason: String) async {
        cancelFailover()
        await performDisconnect(reason: reason, clearConnectingOperation: true)
    }

    private func performDisconnect(reason: String, clearConnectingOperation: Bool) async {
        let token = activeSessionToken
        let drainTask = enqueueReleaseHeldInputsAndDrag(reason: .sessionDisconnected) ?? sendQueueTail
        connectionState = .disconnected
        if clearConnectingOperation, operationState == .connecting {
            activeConnectToken = nil
            operationState = .idle
        }
        await drainTask?.value
        guard activeSessionToken == token else {
            return
        }
        activeSessionToken = UUID()
        sendQueueTail?.cancel()
        sendQueueTail = nil
        resetDispatchedInputTracking()
        receiveLoopTask?.cancel()
        receiveLoopTask = nil
        let transportToClose = activeTransport
        activeTransport = nil
        sessionStateMachine.close(reason: reason)
        resetDisplayFocusStateForSessionEnd(preserveVirtualDisplayForFailover: false)
        videoRenderer.resetForNewSession()
        cursorState.resetCueAndDrag()
        activeDisplayID = nil
        activeShortAuthenticationString = nil
        activeConnectedHostPublicKeyHex = nil
        activeTransportRoute = nil
        activeHostAccessLevel = .fullControl
        await transportToClose?.close()
    }

    func sendControlMessage(_ message: ControlMessage) async {
        _ = await sendControlMessageChecked(message)
    }

    func sendControlMessageChecked(_ message: ControlMessage) async -> Bool {
        guard let transport = activeTransport,
              let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return false
        }
        var didSend = false
        let entry = OutboundFrameEntry.control(frame) { result in
            didSend = result
        }
        await enqueueOrderedFrames([entry], transport: transport, token: activeSessionToken)?.value
        return didSend
    }

    func dispatchInputEvents(
        _ events: [InputEvent],
        allowWhileViewOnly: Bool = false,
        allowWhileUnfocused: Bool = false,
        allowKeyUpCleanup: Bool = false
    ) async {
        await enqueueInputEvents(
            events,
            allowWhileViewOnly: allowWhileViewOnly,
            allowWhileUnfocused: allowWhileUnfocused,
            allowKeyUpCleanup: allowKeyUpCleanup
        )?.value
    }

    @discardableResult
    func enqueueInputEvents(
        _ events: [InputEvent],
        allowWhileViewOnly: Bool = false,
        allowWhileUnfocused: Bool = false,
        allowKeyUpCleanup: Bool = false,
        scrollTag: ScrollDispatchTag = .none,
        preferredSurfaceRevision: UInt64? = nil
    ) -> Task<Void, Never>? {
        guard let transport = activeTransport,
              connectionState.isConnected,
              isEffectiveInputEnabled || allowWhileViewOnly,
              isWorkspaceFocused || allowWhileUnfocused
        else {
            return nil
        }
        let isCleanupBatch = allowWhileViewOnly || allowWhileUnfocused
        let surfaceRevision: UInt64
        if isCleanupBatch {
            surfaceRevision = preferredSurfaceRevision ?? cleanupInputSurfaceRevision
        } else if let readyRevision = readyInputSurfaceRevision {
            surfaceRevision = readyRevision
        } else {
            return nil
        }
        let entries: [OutboundFrameEntry] = events.compactMap { event in
            if isCleanupBatch {
                return .releaseInput(event, surfaceRevision: surfaceRevision)
            }
            if case .pointerButton(_, isDown: false, _, _) = event {
                return .releaseInput(event, surfaceRevision: surfaceRevision)
            }
            if allowKeyUpCleanup, case .key(_, isDown: false, _) = event {
                return .releaseInput(event, surfaceRevision: surfaceRevision)
            }
            guard let payload = try? SurfaceInput(surfaceRevision: surfaceRevision, event: event).encode(),
                  let frame = try? WireFrame(channel: .input, payload: payload)
            else {
                return nil
            }
            return .ordinaryInput(event, frame, surfaceRevision: surfaceRevision, scrollTag: scrollTag)
        }
        return enqueueOrderedFrames(entries, transport: transport, token: activeSessionToken)
    }

    @discardableResult
    private func enqueueOrderedFrames(
        _ entries: [OutboundFrameEntry],
        transport: any ClientTransportSession,
        token: UUID
    ) -> Task<Void, Never>? {
        guard !entries.isEmpty else {
            return nil
        }
        let previous = sendQueueTail
        sendQueueGeneration &+= 1
        let generation = sendQueueGeneration
        let next = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, self.activeSessionToken == token else {
                return
            }
            for entry in entries {
                guard !Task.isCancelled, self.activeSessionToken == token else {
                    return
                }
                await self.sendQueuedEntry(entry, over: transport)
            }
            if self.sendQueueGeneration == generation {
                self.sendQueueTail = nil
            }
        }
        sendQueueTail = next
        return next
    }

    private func sendQueuedEntry(
        _ entry: OutboundFrameEntry,
        over transport: any ClientTransportSession
    ) async {
        switch entry {
        case let .control(frame, onResult):
            do {
                try await transport.sendFrame(frame)
                onResult?(true)
            } catch {
                onResult?(false)
            }
        case let .ordinaryInput(event, frame, surfaceRevision, scrollTag):
            guard shouldSendOrdinaryInput(event, revision: surfaceRevision, scrollTag: scrollTag) else {
                return
            }
            recordDispatchedInput(event, scrollSource: scrollTag.activeSource)
            lastDispatchedSurfaceRevision = surfaceRevision
            try? await transport.sendFrame(frame)
        case let .releaseInput(event, surfaceRevision):
            guard shouldForwardRelease(event),
                  let frame = resolvedReleaseFrame(for: event, surfaceRevision: surfaceRevision)
            else {
                return
            }
            try? await transport.sendFrame(frame)
        }
    }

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
                    await tearDownDroppedSession(reason: "\(error)", token: token, allowAutoFailover: true)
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
        let action: SessionAction
        do {
            action = try sessionStateMachine.handleIncomingFrame(frame)
        } catch {
            await handleIncomingProtocolError(error, token: token)
            return
        }
        switch action {
        case let .acceptControl(message):
            await applyIncomingControl(message, fallbackHostName: fallbackHostName, token: token)
        case .acceptMediaFrame(.video):
            if let packet = try? VideoFramePacket.decode(frame.payload) {
                renderVideoPacket(packet)
            }
        case let .terminate(reason):
            cancelFailover()
            await tearDownDroppedSession(reason: reason, token: token, allowAutoFailover: false)
        case .acceptInput, .acceptMediaFrame:
            break
        }
    }

    private func applyIncomingControl(
        _ message: ControlMessage,
        fallbackHostName: String,
        token: UUID
    ) async {
        switch message {
        case let .welcome(_, hostName, displays, inputEnabled):
            try? sessionStateMachine.setInputEnabled(inputEnabled)
            activeDisplayID = displays.first?.id
            if activeConnectToken == token {
                activeConnectToken = nil
                if operationState == .connecting {
                    operationState = .idle
                }
            }
            connectionState = .connected(
                hostName: hostName.isEmpty ? fallbackHostName : hostName,
                displays: displays,
                hostInputEnabled: inputEnabled
            )
            if !inputEnabled {
                await releaseHeldInputsForHostViewOnly()
            }
        case let .setInputEnabled(enabled):
            if case let .connected(hostName, displays, _) = connectionState {
                connectionState = .connected(
                    hostName: hostName,
                    displays: displays,
                    hostInputEnabled: enabled
                )
            }
            if !enabled {
                await releaseHeldInputsForHostViewOnly()
            }
        case let .displaysUpdated(displays):
            applyDisplaysUpdated(displays)
        case let .windowList(requestID, catalogRevision, windows):
            applyWindowList(requestID: requestID, catalogRevision: catalogRevision, windows: windows)
        case let .surfaceChanged(outcome):
            applySurfaceChanged(outcome)
        case let .ping(timestampMs):
            await sendControlMessage(.pong(timestampMs: timestampMs))
        case .hello, .selectDisplay, .focusWindow, .requestKeyframe, .pong, .clipboardText, .revokeSession,
             .configureVirtualDisplay, .listWindows, .requestSurfaceSync, .clientSignInRequest:
            break
        }
    }

    func tearDownDroppedSession(
        reason: String,
        token: UUID,
        allowAutoFailover: Bool,
        preserveVirtualDisplayForFailover: Bool? = nil
    ) async {
        guard activeSessionToken == token else {
            return
        }
        let wasConnected = connectionState.isConnected
        let droppedHostRecord = activeConnectedHostPublicKeyHex.flatMap { key in
            pairedHosts.first { $0.publicKeyHex == key }
        }
        resetScrollTrackingForBlockedInput()
        _ = keyboardForwarder.pauseAndReleaseAll(reason: .sessionDisconnected)
        _ = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        _ = pictureTouchEngine.cancelActiveTouches(cursor: &cursorState)
        _ = physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState)
        activeSessionToken = UUID()
        if activeConnectToken == token {
            activeConnectToken = nil
            if operationState == .connecting {
                operationState = .idle
            }
        }
        sendQueueTail?.cancel()
        sendQueueTail = nil
        resetDispatchedInputTracking()
        receiveLoopTask = nil
        let existing = activeTransport
        activeTransport = nil
        sessionStateMachine.close(reason: reason)
        resetDisplayFocusStateForSessionEnd(
            preserveVirtualDisplayForFailover: preserveVirtualDisplayForFailover ?? allowAutoFailover
        )
        videoRenderer.resetForNewSession()
        connectionState = .disconnected
        activeDisplayID = nil
        activeShortAuthenticationString = nil
        activeConnectedHostPublicKeyHex = nil
        activeTransportRoute = nil
        activeHostAccessLevel = .fullControl
        lastErrorMessage = reason
        let expectedGeneration = failoverGeneration
        let postTearDownToken = activeSessionToken
        await existing?.close()
        let stillValid = failoverGeneration == expectedGeneration && activeSessionToken == postTearDownToken
        if stillValid, activeConnectToken == nil, !connectionState.isConnected,
           allowAutoFailover, wasConnected, let droppedHostRecord {
            beginAutomaticFailover(for: droppedHostRecord, reason: reason)
        }
    }
}
