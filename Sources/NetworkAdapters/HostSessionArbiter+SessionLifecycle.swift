import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

private struct ValidatedInstallSnapshot {
    let attempt: HostSessionArbiter.PendingHandshake
    let previous: HostSessionArbiter.ActiveConnection?
    let readyBytes: Data
}

struct SessionInstallRequest: Sendable {
    let attemptID: UUID
    let peerID: String
    let routeContext: PeerRouteContext
    let channel: any HostSessionWireChannel
    let mediaRegistrar: HostSessionArbiter.MediaSubsessionRegistrar?
    let mediaSubsession: DualWebSocketSubsession?
}

extension HostSessionArbiter {
    func queuedControlSendCount(for sessionID: UUID) -> Int {
        controlSendQueues[sessionID]?.count ?? 0
    }

    public func flushAudio(forSession sessionID: UUID? = nil) async {
        guard let active = activeConnection, sessionID == nil || active.id == sessionID else { return }
        if let mediaSender = active.mediaSender {
            await mediaSender.flushAudio()
        } else {
            flushQuicAudio(forSession: active.id)
        }
    }

    func runActiveSessionLoop(session: AuthenticatedPeerSession, on channel: any HostSessionWireChannel) async {
        await awaitDisplacementResolution(for: session.sessionID)
        guard let active = activeConnection, active.id == session.sessionID, active.channel === channel else {
            return
        }
        let sessionID = active.id
        startHeartbeatLoopIfNeeded(for: sessionID, transportKind: active.transportKind)
        startFrameDispatchLoop(for: sessionID)
        defer {
            stopHeartbeatLoop(for: sessionID)
            stopControlWriter(for: sessionID, cause: .connectionClosed)
            stopFrameDispatchLoop(for: sessionID)
            liveSessionIDs.remove(sessionID)
        }
        if let sessionEventHandler {
            await sessionEventHandler(.connected(session))
        }
        await awaitDisplacementResolution(for: sessionID)
        let firstMessageLimit = limitWaitForFirstMessage(of: sessionID)
        defer { firstMessageLimit.cancel() }
        do {
            try await exchangeFrames(sessionID: sessionID)
        } catch {
            if activeConnection?.id == sessionID {
                let closing = activeConnection
                activeConnection = nil
                await closing?.mediaSender?.closeMedia()
                await channel.close()
            }
        }
        stopHeartbeatLoop(for: sessionID)
        stopControlWriter(for: sessionID, cause: .connectionClosed)
        stopFrameDispatchLoop(for: sessionID)
        liveSessionIDs.remove(sessionID)
        let wasPreempted = activeConnection != nil && activeConnection?.id != sessionID
        if let sessionEventHandler {
            await sessionEventHandler(
                .disconnected(sessionID: sessionID, peerPublicKey: active.peerPublicKey, wasPreempted: wasPreempted)
            )
        }
    }

    func exchangeFrames(sessionID: UUID) async throws(NetworkAdapterError) {
        while let current = activeConnection,
              current.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(current) {
            let ciphertext = try await current.channel.readEncryptedFrame()
            guard var latest = activeConnection,
                  latest.id == sessionID,
                  isTailscaleConnectionAllowedSynchronously(latest)
            else {
                return
            }
            let plaintext: Data
            do {
                plaintext = try latest.transport.decrypt(ciphertext)
            } catch {
                activeConnection = latest
                throw .noise(error)
            }
            let frame: WireFrame
            do throws(ProtocolError) {
                frame = try WireFrame.decode(plaintext)
            } catch {
                activeConnection = latest
                throw .protocolViolation(error)
            }
            activeConnection = latest
            if await interceptControlHeartbeatIfNeeded(frame, sessionID: sessionID) {
                continue
            }
            if try await dispatchDecodedFrame(frame, sessionID: sessionID) {
                return
            }
        }
    }

    func dispatchIncomingMediaFrame(_ frame: WireFrame, sessionID: UUID) async throws(NetworkAdapterError) {
        guard frame.channel.webSocketLane == .media else {
            throw .protocolViolation(.invalidState(expected: "media lane", actual: "\(frame.channel)"))
        }
        _ = try await dispatchDecodedFrame(frame, sessionID: sessionID)
    }

    func installActiveSession(
        _ request: SessionInstallRequest,
        transport: inout TransportSession
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        try ensurePendingAttemptValid(request.attemptID)
        try ensureTailscalePolicyAllows(request.routeContext)
        guard pendingHandshakes[request.attemptID] != nil else { throw .unauthorizedPeer }
        let machine = try makeSessionStateMachine(peerID: request.peerID)
        let remoteKey = transport.remoteStaticPublicKey
        if let existing = activeConnection, existing.peerPublicKey != remoteKey {
            throw .hostBusy
        }
        let sessionID = UUID()
        let mediaRegistration = try await registerMediaIfNeeded(
            registrar: request.mediaRegistrar,
            sessionID: sessionID,
            subsession: request.mediaSubsession
        )
        let snapshot = try await revalidateOrRollbackMedia(
            request: request,
            remoteKey: remoteKey,
            mediaRegistration: mediaRegistration,
            transport: &transport
        )
        if let mediaRegistration, mediaRegistration.awaitBind != nil, mediaRegistration.finishAttach != nil {
            return try await commitDeferredMediaSession(
                request: request,
                sessionID: sessionID,
                readyBytes: snapshot.readyBytes,
                mediaRegistration: mediaRegistration,
                state: (transport, machine)
            )
        }
        activeConnection = makeActiveConnection(
            sessionID: sessionID,
            attempt: snapshot.attempt,
            request: request,
            mediaRegistration: mediaRegistration,
            state: (transport, machine)
        )
        liveSessionIDs.insert(sessionID)
        do throws(NetworkAdapterError) {
            try await commitInstalledSession(
                sessionID: sessionID,
                previous: snapshot.previous,
                attemptID: request.attemptID
            ) { () async throws(NetworkAdapterError) in
                try await sendReady(snapshot.readyBytes, on: request.channel)
            }
        } catch {
            await mediaRegistration?.rollback()
            throw error
        }
        return makeAuthenticatedPeerSession(
            sessionID: sessionID,
            request: request,
            attempt: snapshot.attempt,
            state: (transport, machine)
        )
    }

    private func commitDeferredMediaSession(
        request: SessionInstallRequest,
        sessionID: UUID,
        readyBytes: Data,
        mediaRegistration: MediaSubsessionRegistration,
        state: (transport: TransportSession, machine: SessionStateMachine)
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        guard let awaitBind = mediaRegistration.awaitBind,
              let finishAttach = mediaRegistration.finishAttach
        else {
            throw .connectionClosed
        }
        let remoteKey = state.transport.remoteStaticPublicKey
        var mediaReadySent = false
        pendingHandshakes[request.attemptID]?.pendingMedia = PendingMedia(
            transport: state.transport,
            rollback: mediaRegistration.rollback
        )
        do throws(NetworkAdapterError) {
            try await sendReady(readyBytes, on: request.channel)
            try await awaitBind()
            _ = try validateDeferredInstallPreconditions(request: request, remoteKey: remoteKey)
            try await finishAttach()
            mediaReadySent = true
            let attempt = try validateDeferredInstallPreconditions(request: request, remoteKey: remoteKey)
            pendingHandshakes[request.attemptID]?.pendingMedia = nil
            let previous = activeConnection
            activeConnection = makeActiveConnection(
                sessionID: sessionID,
                attempt: attempt,
                request: request,
                mediaRegistration: mediaRegistration,
                state: state
            )
            liveSessionIDs.insert(sessionID)
            if attempt.isPersistingPeer {
                committedPairingRevocationGenerations[attempt.peerPublicKey] = attempt.revocationGeneration
                removeSavedPairingAttempt(request.attemptID, for: attempt.peerPublicKey)
            }
            if let activateMedia = mediaRegistration.activateMedia {
                await activateMedia()
            }
            if let previous {
                stopFrameDispatchLoop(for: previous.id)
                liveSessionIDs.remove(previous.id)
                await previous.mediaSender?.closeMedia()
                await previous.channel.close()
            }
            if activeConnection?.id != sessionID {
                liveSessionIDs.remove(sessionID)
            }
            return makeAuthenticatedPeerSession(sessionID: sessionID, request: request, attempt: attempt, state: state)
        } catch {
            guard let pending = pendingHandshakes[request.attemptID]?.pendingMedia else { throw error }
            pendingHandshakes[request.attemptID]?.pendingMedia = nil
            if !mediaReadySent, error == .unauthorizedPeer || error == .hostBusy {
                await mediaRegistration.rejectBoundMedia?(error.rejectionCode)
            } else if mediaReadySent, error == .unauthorizedPeer {
                await closeRevokedChannel(request.channel, reason: .peerRevoked, transport: pending.transport)
            }
            await pending.rollback()
            throw error
        }
    }

    private func validateDeferredInstallPreconditions(
        request: SessionInstallRequest,
        remoteKey: NoisePublicKey
    ) throws(NetworkAdapterError) -> PendingHandshake {
        guard !Task.isCancelled else { throw .connectionClosed }
        try ensurePendingAttemptValid(request.attemptID)
        try ensureTailscalePolicyAllows(request.routeContext)
        guard let attempt = pendingHandshakes[request.attemptID] else {
            throw .unauthorizedPeer
        }
        if let existing = activeConnection, existing.peerPublicKey != remoteKey {
            throw .hostBusy
        }
        return attempt
    }

    private func makeAuthenticatedPeerSession(
        sessionID: UUID,
        request: SessionInstallRequest,
        attempt: PendingHandshake,
        state: (transport: TransportSession, machine: SessionStateMachine)
    ) -> AuthenticatedPeerSession {
        AuthenticatedPeerSession(
            sessionID: sessionID,
            peerID: request.peerID,
            peerPublicKey: state.transport.remoteStaticPublicKey,
            shortAuthenticationString: state.transport.shortAuthenticationString,
            wasNewlyPaired: attempt.isPersistingPeer,
            sessionState: state.machine,
            transportKind: request.routeContext.transportKind
        )
    }

    private func makeSessionStateMachine(peerID: String) throws(NetworkAdapterError) -> SessionStateMachine {
        var machine = SessionStateMachine(requiresNegotiation: true, localFeatures: localProtocolFeatures)
        do {
            try machine.completeHandshake(peerID: peerID, inputEnabled: defaultInputEnabled)
        } catch {
            throw .protocolViolation(error)
        }
        return machine
    }

    private func revalidateOrRollbackMedia(
        request: SessionInstallRequest,
        remoteKey: NoisePublicKey,
        mediaRegistration: MediaSubsessionRegistration?,
        transport: inout TransportSession
    ) async throws(NetworkAdapterError) -> ValidatedInstallSnapshot {
        do throws(NetworkAdapterError) {
            guard !Task.isCancelled else { throw .connectionClosed }
            try ensurePendingAttemptValid(request.attemptID)
            try ensureTailscalePolicyAllows(request.routeContext)
            guard let refreshedAttempt = pendingHandshakes[request.attemptID] else { throw .unauthorizedPeer }
            let currentActive = activeConnection
            if let existing = currentActive, existing.peerPublicKey != remoteKey {
                throw .hostBusy
            }
            let readyBytes = try encodeServerHandshakeReady(transport: &transport)
            return ValidatedInstallSnapshot(attempt: refreshedAttempt, previous: currentActive, readyBytes: readyBytes)
        } catch {
            await mediaRegistration?.rollback()
            throw error
        }
    }

    private func makeActiveConnection(
        sessionID: UUID,
        attempt: PendingHandshake,
        request: SessionInstallRequest,
        mediaRegistration: MediaSubsessionRegistration?,
        state: (transport: TransportSession, machine: SessionStateMachine)
    ) -> ActiveConnection {
        ActiveConnection(
            id: sessionID,
            listenerID: request.routeContext.listenerID,
            listenerEpoch: request.routeContext.acceptedEpoch,
            peerPublicKey: state.transport.remoteStaticPublicKey,
            revocationGeneration: attempt.revocationGeneration,
            channel: request.channel,
            mediaSender: mediaRegistration?.mediaSender,
            transport: state.transport,
            stateMachine: state.machine,
            shortAuthenticationString: state.transport.shortAuthenticationString,
            transportKind: request.routeContext.transportKind,
            remoteAddress: request.routeContext.remoteAddress,
            tailscalePeerIdentity: request.routeContext.tailscalePeerIdentity,
            tailscalePolicyGeneration: tailscalePolicyGeneration,
            tailscaleLocalAPIGeneration: request.routeContext.tailscaleLocalAPIGeneration
        )
    }

    private func registerMediaIfNeeded(
        registrar: MediaSubsessionRegistrar?,
        sessionID: UUID,
        subsession: DualWebSocketSubsession?
    ) async throws(NetworkAdapterError) -> MediaSubsessionRegistration? {
        guard let registrar else {
            return nil
        }
        guard let subsession else {
            throw .noise(.invalidHandshakeState)
        }
        return try await registrar(sessionID, subsession)
    }

    private func dispatchDecodedFrame(
        _ frame: WireFrame,
        sessionID: UUID
    ) async throws(NetworkAdapterError) -> Bool {
        guard var latest = activeConnection,
              latest.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(latest)
        else {
            return true
        }
        holdWatches[sessionID]?.lastHeard = waitClock.now()
        let action: SessionAction
        do throws(ProtocolError) {
            if frame.channel == .control,
               case .setInputEnabled = try ControlMessage.decode(frame.payload) {
                throw ProtocolError.inputDisabledByHost
            }
            action = try latest.stateMachine.handleIncomingFrame(frame)
        } catch ProtocolError.inputDisabledByHost {
            activeConnection = latest
            if let rejectedInputHandler {
                await rejectedInputHandler(.inputDisabledByHost)
            }
            return false
        } catch {
            activeConnection = latest
            if frame.channel == .control,
               let message = try? ControlMessage.decode(frame.payload),
               PreNegotiationCareRejection.isClientCareControlMessage(message),
               let rejectedPreNegotiationCareHandler {
                await rejectedPreNegotiationCareHandler(PreNegotiationCareRejection(
                    sessionID: sessionID,
                    peerPublicKey: latest.peerPublicKey,
                    message: message
                ))
            }
            throw .protocolViolation(error)
        }
        activeConnection = latest
        guard await enqueueOrDispatchSessionAction(action, sessionID: sessionID, active: latest) else {
            return true
        }
        if case .terminate = action {
            if activeConnection?.id == sessionID {
                activeConnection = nil
            }
            await latest.mediaSender?.closeMedia()
            await latest.channel.close()
            return true
        }
        return false
    }

    private func commitInstalledSession(
        sessionID: UUID,
        previous: ActiveConnection?,
        attemptID: UUID,
        deliveryStep: () async throws(NetworkAdapterError) -> Void
    ) async throws(NetworkAdapterError) {
        guard let attempt = pendingHandshakes[attemptID] else {
            liveSessionIDs.remove(sessionID)
            throw .unauthorizedPeer
        }
        if let previous {
            displacedConnections[previous.id] = previous
        }
        defer {
            if let previous {
                displacedConnections.removeValue(forKey: previous.id)
                resumeDisplacementWaiters(for: previous.id)
            }
        }
        do throws(NetworkAdapterError) {
            try await deliveryStep()
        } catch {
            liveSessionIDs.remove(sessionID)
            await restorePreviousConnectionIfStillValid(
                previous,
                replacing: sessionID,
                listenerID: attempt.listenerID,
                acceptedEpoch: attempt.serverEpoch
            )
            throw error
        }
        guard let active = activeConnection,
              active.id == sessionID,
              isTailscaleConnectionAllowedSynchronously(active)
        else {
            await disconnectSessionIfTracked(sessionID)
            if let previous {
                await disconnectSessionIfTracked(previous.id)
            }
            throw .connectionClosed
        }
        if attempt.isPersistingPeer {
            committedPairingRevocationGenerations[attempt.peerPublicKey] = attempt.revocationGeneration
            removeSavedPairingAttempt(attemptID, for: attempt.peerPublicKey)
        }
        if let previous {
            displacedConnections.removeValue(forKey: previous.id)
            resumeDisplacementWaiters(for: previous.id)
            stopControlWriter(for: previous.id, cause: .connectionClosed)
            stopFrameDispatchLoop(for: previous.id)
            liveSessionIDs.remove(previous.id)
            await previous.mediaSender?.closeMedia()
            await previous.channel.close()
        }
        if activeConnection?.id != sessionID {
            liveSessionIDs.remove(sessionID)
        }
    }

    private func restorePreviousConnectionIfStillValid(
        _ previous: ActiveConnection?,
        replacing candidateSessionID: UUID,
        listenerID: UUID,
        acceptedEpoch: UInt64
    ) async {
        guard activeConnection?.id == candidateSessionID else {
            if let previous, displacedConnections.removeValue(forKey: previous.id) != nil {
                await cleanupDisplacedConnection(previous, clearActive: false)
            }
            return
        }
        guard let previous else {
            activeConnection = nil
            return
        }
        await awaitInFlightControlSend(for: previous.id)
        guard activeConnection?.id == candidateSessionID else {
            if displacedConnections.removeValue(forKey: previous.id) != nil {
                await cleanupDisplacedConnection(previous, clearActive: false)
            }
            return
        }
        let latestPrevious = displacedConnections.removeValue(forKey: previous.id)
        if let latestPrevious,
           liveSessionIDs.contains(latestPrevious.id),
           isListenerEpochValid(listenerID: listenerID, epoch: acceptedEpoch),
           listenerEpochs[latestPrevious.listenerID] != nil,
           !isPeerRevoked(latestPrevious.peerPublicKey, since: latestPrevious.revocationGeneration),
           isTailscaleConnectionStillAuthorized(latestPrevious) {
            activeConnection = latestPrevious
            startHeartbeatLoopIfNeeded(for: latestPrevious.id, transportKind: latestPrevious.transportKind)
            resumeDisplacementWaiters(for: previous.id)
        } else {
            await cleanupDisplacedConnection(previous, clearActive: true)
        }
    }
}
