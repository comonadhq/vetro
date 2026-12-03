import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

private enum OutboundFrameEntry {
    case control(WireFrame)
    case ordinaryInput(InputEvent, WireFrame)
    case releaseInput(InputEvent, WireFrame)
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
    ) throws -> (transport: any ClientTransportSession, hostKey: NoisePublicKey) {
        let identity = try identityStore.loadOrCreateStaticKey()
        let hostKey = try record.noisePublicKey()
        let transport = transportFactory(identity.key)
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
        let remoteRevoked = !draft.route.isLocalNetwork && !effectiveEntitlement().canUseBYORemote
        guard persisted, !remoteRevoked, activeSessionToken == draft.token else {
            await draft.transport.close()
            if remoteRevoked {
                upgradePromptReason = .remoteTransport
                lastErrorMessage = ClientPairingError.remoteTransportRequiresPersonal.userMessage
            }
            if activeSessionToken == draft.token {
                activeSessionToken = UUID()
                activeTransport = nil
                activeConnectedHostPublicKeyHex = nil
                activeTransportRoute = nil
                activeHostAccessLevel = .fullControl
                connectionState = .disconnected
            }
            if remoteRevoked {
                throw ClientPairingError.remoteTransportRequiresPersonal
            }
            return false
        }

        var nextMachine = SessionStateMachine()
        try nextMachine.completeHandshake(peerID: draft.record.publicKeyHex, inputEnabled: false)
        sessionStateMachine = nextMachine
        dispatchedHeldScancodes.removeAll()
        dispatchedHeldButtons.removeAll()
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
                hostName: draft.record.hostName
            )
        }
        return true
    }

    func selectDisplay(_ displayID: UInt32) async {
        activeDisplayID = displayID
        await sendControlMessage(.selectDisplay(requestID: UUID(), displayID: displayID))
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
        dispatchedHeldScancodes.removeAll()
        dispatchedHeldButtons.removeAll()
        receiveLoopTask?.cancel()
        receiveLoopTask = nil
        let transportToClose = activeTransport
        activeTransport = nil
        sessionStateMachine.close(reason: reason)
        videoRenderer.resetForNewSession()
        cursorState.resetCueAndDrag()
        activeDisplayID = nil
        activeShortAuthenticationString = nil
        activeConnectedHostPublicKeyHex = nil
        activeTransportRoute = nil
        activeHostAccessLevel = .fullControl
        await transportToClose?.close()
    }

    @discardableResult
    func enqueueReleaseHeldInputsAndDrag(reason: KeyboardPauseReason) -> Task<Void, Never>? {
        var releaseEvents = keyboardForwarder.pauseAndReleaseAll(reason: reason)
        let cancelledTrackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledTrackpad.events)
        releaseEvents.append(contentsOf: physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState))
        guard !releaseEvents.isEmpty else {
            return nil
        }
        return enqueueInputEvents(releaseEvents, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func sendControlMessage(_ message: ControlMessage) async {
        guard let transport = activeTransport,
              let payload = try? message.encode(),
              let frame = try? WireFrame(channel: .control, payload: payload)
        else {
            return
        }
        await enqueueOrderedFrames([.control(frame)], transport: transport, token: activeSessionToken)?.value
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
        allowKeyUpCleanup: Bool = false
    ) -> Task<Void, Never>? {
        guard let transport = activeTransport,
              connectionState.isConnected,
              isEffectiveInputEnabled || allowWhileViewOnly,
              isWorkspaceFocused || allowWhileUnfocused
        else {
            return nil
        }
        let isCleanupBatch = allowWhileViewOnly || allowWhileUnfocused
        let entries: [OutboundFrameEntry] = events.compactMap { event in
            guard let payload = try? SurfaceInput(surfaceRevision: 1, event: event).encode(),
                  let frame = try? WireFrame(channel: .input, payload: payload)
            else {
                return nil
            }
            if isCleanupBatch {
                return .releaseInput(event, frame)
            }
            if case .pointerButton(_, isDown: false, _, _) = event {
                return .releaseInput(event, frame)
            }
            if allowKeyUpCleanup, case .key(_, isDown: false, _) = event {
                return .releaseInput(event, frame)
            }
            return .ordinaryInput(event, frame)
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
        case let .control(frame):
            try? await transport.sendFrame(frame)
        case let .ordinaryInput(event, frame):
            guard isEffectiveInputEnabled, isWorkspaceFocused else {
                return
            }
            recordDispatchedInput(event)
            try? await transport.sendFrame(frame)
        case let .releaseInput(event, frame):
            guard shouldForwardRelease(event) else {
                return
            }
            try? await transport.sendFrame(frame)
        }
    }

    private func recordDispatchedInput(_ event: InputEvent) {
        switch event {
        case let .key(scancode, isDown, _):
            if isDown {
                dispatchedHeldScancodes.insert(scancode)
            } else {
                dispatchedHeldScancodes.remove(scancode)
            }
        case let .pointerButton(button, isDown, _, _):
            if isDown {
                dispatchedHeldButtons.insert(button)
            } else {
                dispatchedHeldButtons.remove(button)
            }
        case .pointerMove, .scroll, .dictatedText, .systemAction:
            break
        }
    }

    private func shouldForwardRelease(_ event: InputEvent) -> Bool {
        switch event {
        case let .key(scancode, isDown, _) where !isDown:
            dispatchedHeldScancodes.remove(scancode) != nil
        case let .pointerButton(button, isDown, _, _) where !isDown:
            dispatchedHeldButtons.remove(button) != nil
        default:
            true
        }
    }

    func runReceiveLoop(
        transport: any ClientTransportSession,
        token: UUID,
        hostName: String
    ) async {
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
        guard let action = try? sessionStateMachine.handleIncomingFrame(frame) else {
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
        case let .ping(timestampMs):
            await sendControlMessage(.pong(timestampMs: timestampMs))
        case .hello, .selectDisplay, .focusWindow, .requestKeyframe, .pong, .clipboardText, .revokeSession,
             .configureVirtualDisplay, .displaysUpdated, .listWindows, .windowList, .surfaceChanged,
             .requestSurfaceSync:
            break
        }
    }

    private func releaseHeldInputsForHostViewOnly() async {
        var releaseEvents = keyboardForwarder.releaseAllHeldKeysWithoutPausing()
        let cancelledTrackpad = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
        releaseEvents.append(contentsOf: cancelledTrackpad.events)
        releaseEvents.append(contentsOf: physicalPointerTracker.releaseAllHeldButtons(cursor: cursorState))
        guard !releaseEvents.isEmpty else {
            return
        }
        await dispatchInputEvents(releaseEvents, allowWhileViewOnly: true, allowWhileUnfocused: true)
    }

    func tearDownDroppedSession(reason: String, token: UUID, allowAutoFailover: Bool) async {
        guard activeSessionToken == token else {
            return
        }
        let wasConnected = connectionState.isConnected
        let droppedHostRecord = activeConnectedHostPublicKeyHex.flatMap { key in
            pairedHosts.first { $0.publicKeyHex == key }
        }
        _ = keyboardForwarder.pauseAndReleaseAll(reason: .sessionDisconnected)
        _ = trackpadEngine.cancelActiveTouches(cursor: &cursorState)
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
        dispatchedHeldScancodes.removeAll()
        dispatchedHeldButtons.removeAll()
        receiveLoopTask = nil
        let existing = activeTransport
        activeTransport = nil
        sessionStateMachine.close(reason: reason)
        videoRenderer.resetForNewSession()
        connectionState = .disconnected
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
