import CoreProtocol
import CryptoNoise
import Foundation
import Network

extension HostQuicServer {
    func handleIncomingConnection(_ connection: NWConnection, acceptedEpoch: UInt64) async {
        guard isServerEpochValid(acceptedEpoch) else {
            abortUnstartedConnection(connection)
            return
        }
        let connectionID = UUID()
        connectingConnections[connectionID] = connection
        do {
            try await waitUntilConnectionReady(connection, queue: queue)
        } catch {
            connectingConnections.removeValue(forKey: connectionID)
            connection.cancel()
            return
        }
        connectingConnections.removeValue(forKey: connectionID)
        guard isServerEpochValid(acceptedEpoch) else {
            connection.cancel()
            return
        }
        let channel = QuicStreamChannel(connection: connection)
        let session: AuthenticatedPeerSession
        do {
            session = try await authenticatePeer(on: channel, acceptedEpoch: acceptedEpoch)
        } catch {
            if isServerEpochValid(acceptedEpoch),
               let rejectionData = try? HandshakeServerResponse.rejected(error.rejectionCode).encode() {
                try? await channel.sendRaw(rejectionData)
            }
            await channel.close()
            return
        }
        guard let active = activeConnection, active.channel === channel else {
            return
        }
        let sessionID = active.id
        defer {
            liveSessionIDs.remove(sessionID)
        }
        if let sessionEventHandler {
            await sessionEventHandler(.connected(session))
        }
        do {
            try await exchangeFrames(sessionID: sessionID)
        } catch {
            if activeConnection?.id == sessionID {
                activeConnection = nil
                await channel.close()
            }
        }
        let wasPreempted = activeConnection != nil && activeConnection?.id != sessionID
        if let sessionEventHandler {
            await sessionEventHandler(
                .disconnected(sessionID: sessionID, peerPublicKey: active.peerPublicKey, wasPreempted: wasPreempted)
            )
        }
    }

    func authenticatePeer(
        on channel: QuicStreamChannel,
        acceptedEpoch: UInt64
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        try ensureServerEpochValid(acceptedEpoch)
        let channelID = UUID()
        acceptedChannels[channelID] = channel
        defer { acceptedChannels.removeValue(forKey: channelID) }

        let clientMessage = try await channel.readClientHandshake()
        try ensureServerEpochValid(acceptedEpoch)
        switch clientMessage {
        case let .pairing(ticketID, noiseMessage1):
            return try await authenticatePairingPeer(
                ticketID: ticketID,
                noiseMessage1: noiseMessage1,
                acceptedEpoch: acceptedEpoch,
                on: channel
            )
        case let .reconnect(noiseMessage1):
            return try await authenticateReconnectPeer(
                noiseMessage1: noiseMessage1,
                acceptedEpoch: acceptedEpoch,
                on: channel
            )
        }
    }

    func authenticatePairingPeer(
        ticketID: Data,
        noiseMessage1: Data,
        acceptedEpoch: UInt64,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let ticket = try await pairingRegistry.consume(ticketID: ticketID, nowUnixSeconds: clock())
        let responderResult = try runResponderNoiseHandshake(
            hostStaticKey: hostStaticKey,
            pattern: .ikPSK2,
            preSharedKey: ticket.preSharedKey,
            noiseMessage1: noiseMessage1
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        let attemptRevocationGeneration = revocationGenerations[remoteKey] ?? 0
        let attemptID = try reserveHandshakeSlot(
            for: remoteKey,
            on: channel,
            acceptedEpoch: acceptedEpoch,
            expectedRevocationGeneration: attemptRevocationGeneration
        )
        defer { releaseHandshakeSlot(attemptID) }

        let message2Bytes = try HandshakeServerResponse.accepted(noiseMessage2: responderResult.message2).encode()
        try await channel.sendRaw(message2Bytes)

        var transport = responderResult.transport
        try await verifyClientHandshakeConfirmation(on: channel, transport: &transport)
        try ensurePendingAttemptValid(attemptID)

        if ticket.mode.requiresManualSASConfirmation {
            let confirmed = await awaitManualSASConfirmation(
                attemptID: attemptID,
                ticket: ticket,
                sas: transport.shortAuthenticationString,
                on: channel
            )
            guard confirmed else {
                throw .manualVerificationDenied
            }
            try ensurePendingAttemptValid(attemptID)
        }
        return try await persistAndInstallPairedPeer(
            attemptID: attemptID,
            attemptRevocationGeneration: attemptRevocationGeneration,
            responderResult: responderResult,
            transport: &transport,
            on: channel
        )
    }

    func persistAndInstallPairedPeer(
        attemptID: UUID,
        attemptRevocationGeneration: UInt64,
        responderResult: ResponderHandshakeOutput,
        transport: inout TransportSession,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        let wasAlreadyPaired = try await peerStore.containsPeer(publicKey: remoteKey)
        try ensurePendingAttemptValid(attemptID)

        let peerID = String(remoteKey.hexString.prefix(16))
        let peerName = parseNoiseClientName(from: responderResult.clientPayload) ?? "Paired Client"
        let peer = PairedPeer(id: peerID, name: peerName, publicKey: remoteKey, pairedAtUnixSeconds: clock())
        pendingHandshakes[attemptID]?.isPersistingPeer = true
        try await peerStore.savePeer(peer)
        do throws(NetworkAdapterError) {
            try ensurePendingAttemptValid(attemptID)
            activeSavedPairingAttempts[remoteKey, default: [:]][attemptID] = attemptRevocationGeneration
            return try await installActiveSession(
                attemptID: attemptID,
                peerID: peerID,
                transport: &transport,
                wasNewlyPaired: true,
                on: channel
            )
        } catch {
            removeSavedPairingAttempt(attemptID, for: remoteKey)
            let wasRevoked = isPeerRevoked(remoteKey, since: attemptRevocationGeneration)
            let hasCommittedUnrevokedPairing = committedPairingRevocationGenerations[remoteKey].map {
                !isPeerRevoked(remoteKey, since: $0)
            } ?? false
            let hasOtherInFlightUnrevokedSave = (activeSavedPairingAttempts[remoteKey] ?? [:]).values.contains {
                !isPeerRevoked(remoteKey, since: $0)
            }
            let shouldPreservePeer = hasCommittedUnrevokedPairing
                || hasOtherInFlightUnrevokedSave
                || (wasAlreadyPaired && !wasRevoked)
            if !shouldPreservePeer {
                activeRevocations[remoteKey, default: 0] += 1
                defer { decrementActiveRevocation(for: remoteKey) }
                if wasRevoked {
                    revocationGenerations[remoteKey, default: 0] &+= 1
                }
                try? await peerStore.revokePeer(publicKey: remoteKey)
            }
            throw error
        }
    }

    func authenticateReconnectPeer(
        noiseMessage1: Data,
        acceptedEpoch: UInt64,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let responderResult = try runResponderNoiseHandshake(
            hostStaticKey: hostStaticKey,
            pattern: .ik,
            preSharedKey: nil,
            noiseMessage1: noiseMessage1
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        try ensurePeerNotRevoking(remoteKey)
        let expectedRevocationGeneration = revocationGenerations[remoteKey] ?? 0
        let peers = try await peerStore.loadPeers()
        let allowedKeys = peers.compactMap { try? $0.noisePublicKey() }
        guard responderResult.transport.isRemoteStaticAuthorized(in: allowedKeys) else {
            throw .unauthorizedPeer
        }
        let attemptID = try reserveHandshakeSlot(
            for: remoteKey,
            on: channel,
            acceptedEpoch: acceptedEpoch,
            expectedRevocationGeneration: expectedRevocationGeneration
        )
        defer { releaseHandshakeSlot(attemptID) }

        let message2Bytes = try HandshakeServerResponse.accepted(noiseMessage2: responderResult.message2).encode()
        try await channel.sendRaw(message2Bytes)

        var transport = responderResult.transport
        try await verifyClientHandshakeConfirmation(on: channel, transport: &transport)
        try ensurePendingAttemptValid(attemptID)
        let peerID = String(remoteKey.hexString.prefix(16))
        return try await installActiveSession(
            attemptID: attemptID,
            peerID: peerID,
            transport: &transport,
            wasNewlyPaired: false,
            on: channel
        )
    }

    func isServerEpochValid(_ acceptedEpoch: UInt64) -> Bool {
        !isStopped && acceptedEpoch == serverEpoch
    }

    func ensureServerEpochValid(_ acceptedEpoch: UInt64) throws(NetworkAdapterError) {
        guard isServerEpochValid(acceptedEpoch) else {
            throw .connectionClosed
        }
    }

    func decrementActiveRevocation(for publicKey: NoisePublicKey) {
        let remaining = (activeRevocations[publicKey] ?? 1) - 1
        if remaining <= 0 {
            activeRevocations.removeValue(forKey: publicKey)
        } else {
            activeRevocations[publicKey] = remaining
        }
    }

    func ensurePeerNotRevoking(_ publicKey: NoisePublicKey) throws(NetworkAdapterError) {
        let hasRevokedSavePendingCleanup = pendingHandshakes.values.contains { attempt in
            attempt.peerPublicKey == publicKey
                && attempt.isPersistingPeer
                && (attempt.isInvalidated || isPeerRevoked(publicKey, since: attempt.revocationGeneration))
        }
        guard (activeRevocations[publicKey] ?? 0) == 0, !hasRevokedSavePendingCleanup else {
            throw .unauthorizedPeer
        }
    }

    func isPeerRevoked(_ publicKey: NoisePublicKey, since generation: UInt64) -> Bool {
        (activeRevocations[publicKey] ?? 0) > 0 || (revocationGenerations[publicKey] ?? 0) != generation
    }

    func reserveHandshakeSlot(
        for remoteKey: NoisePublicKey,
        on channel: QuicStreamChannel,
        acceptedEpoch: UInt64,
        expectedRevocationGeneration: UInt64
    ) throws(NetworkAdapterError) -> UUID {
        try ensureServerEpochValid(acceptedEpoch)
        try ensurePeerNotRevoking(remoteKey)
        guard !isPeerRevoked(remoteKey, since: expectedRevocationGeneration) else {
            throw .unauthorizedPeer
        }
        for pending in pendingHandshakes.values where !pending.isInvalidated && pending.peerPublicKey != remoteKey {
            throw .hostBusy
        }
        if let existing = activeConnection, existing.peerPublicKey != remoteKey {
            throw .hostBusy
        }
        let attemptID = UUID()
        pendingHandshakes[attemptID] = PendingHandshake(
            peerPublicKey: remoteKey,
            channel: channel,
            serverEpoch: acceptedEpoch,
            revocationGeneration: expectedRevocationGeneration,
            isPersistingPeer: false,
            isInvalidated: false
        )
        return attemptID
    }

    func ensurePendingAttemptValid(_ attemptID: UUID) throws(NetworkAdapterError) {
        guard let attempt = pendingHandshakes[attemptID] else {
            throw .unauthorizedPeer
        }
        try ensureServerEpochValid(attempt.serverEpoch)
        guard !attempt.isInvalidated,
              !isPeerRevoked(attempt.peerPublicKey, since: attempt.revocationGeneration) else {
            throw .unauthorizedPeer
        }
    }

    func invalidatePendingHandshakes(for publicKey: NoisePublicKey) -> [QuicStreamChannel] {
        var channels: [QuicStreamChannel] = []
        for (id, var attempt) in pendingHandshakes where attempt.peerPublicKey == publicKey {
            attempt.isInvalidated = true
            pendingHandshakes[id] = attempt
            activeManualSASTasks.removeValue(forKey: id)?.cancel()
            channels.append(attempt.channel)
        }
        return channels
    }

    func invalidateAllPendingHandshakes() -> [QuicStreamChannel] {
        var channels: [QuicStreamChannel] = []
        for (id, var attempt) in pendingHandshakes {
            attempt.isInvalidated = true
            pendingHandshakes[id] = attempt
            activeManualSASTasks.removeValue(forKey: id)?.cancel()
            channels.append(attempt.channel)
        }
        return channels
    }

    func cancelAllManualSASTasks() {
        let tasks = Array(activeManualSASTasks.values)
        activeManualSASTasks.removeAll()
        for task in tasks {
            task.cancel()
        }
    }

    private func awaitManualSASConfirmation(
        attemptID: UUID,
        ticket: PairingTicket,
        sas: String,
        on channel: QuicStreamChannel
    ) async -> Bool {
        let remainingSeconds = ticket.expiresAtUnixSeconds - clock()
        guard remainingSeconds > 0, activeManualOfferTicketID == ticket.ticketID else {
            return false
        }
        let request = ManualSASRequest(
            ticketID: ticket.ticketID,
            attemptID: attemptID,
            shortAuthenticationString: sas
        )
        let expectedOfferGeneration = pairingOfferGeneration
        let verifier = manualSASVerifier
        let verifierTask = Task<Bool, Never> {
            await verifier(request)
        }
        activeManualSASTasks[attemptID] = verifierTask
        defer {
            activeManualSASTasks.removeValue(forKey: attemptID)
            if activeManualOfferTicketID == ticket.ticketID {
                activeManualOfferTicketID = nil
            }
        }
        await channel.setDisconnectHandler {
            verifierTask.cancel()
        }
        let expiryTask = Task {
            do {
                try await Task.sleep(for: .seconds(remainingSeconds))
                verifierTask.cancel()
            } catch {
                return
            }
        }
        let approved = await verifierTask.value
        expiryTask.cancel()
        await expiryTask.value
        await channel.setDisconnectHandler(nil)
        return approved && !verifierTask.isCancelled && pairingOfferGeneration == expectedOfferGeneration
    }

    func releaseHandshakeSlot(_ attemptID: UUID) {
        pendingHandshakes.removeValue(forKey: attemptID)
    }

    func removeSavedPairingAttempt(_ attemptID: UUID, for publicKey: NoisePublicKey) {
        guard var attempts = activeSavedPairingAttempts[publicKey] else {
            return
        }
        attempts.removeValue(forKey: attemptID)
        if attempts.isEmpty {
            activeSavedPairingAttempts.removeValue(forKey: publicKey)
        } else {
            activeSavedPairingAttempts[publicKey] = attempts
        }
    }

    func installActiveSession(
        attemptID: UUID,
        peerID: String,
        transport: inout TransportSession,
        wasNewlyPaired: Bool,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        try ensurePendingAttemptValid(attemptID)
        guard let attempt = pendingHandshakes[attemptID] else {
            throw .unauthorizedPeer
        }
        var machine = SessionStateMachine()
        do {
            try machine.completeHandshake(peerID: peerID, inputEnabled: defaultInputEnabled)
        } catch {
            throw .protocolViolation(error)
        }
        let remoteKey = transport.remoteStaticPublicKey
        let previous = activeConnection
        if let existing = previous {
            guard existing.peerPublicKey == remoteKey else {
                throw .hostBusy
            }
        }
        let readyBytes = try encodeServerHandshakeReady(transport: &transport)
        let sessionID = UUID()
        activeConnection = ActiveConnection(
            id: sessionID,
            peerPublicKey: remoteKey,
            revocationGeneration: attempt.revocationGeneration,
            channel: channel,
            transport: transport,
            stateMachine: machine,
            shortAuthenticationString: transport.shortAuthenticationString
        )
        liveSessionIDs.insert(sessionID)
        do throws(NetworkAdapterError) {
            try await channel.sendRaw(readyBytes)
        } catch {
            liveSessionIDs.remove(sessionID)
            restorePreviousConnectionIfStillValid(
                previous,
                replacing: sessionID,
                acceptedEpoch: attempt.serverEpoch
            )
            throw error
        }
        guard activeConnection?.id == sessionID else {
            liveSessionIDs.remove(sessionID)
            throw .connectionClosed
        }
        if wasNewlyPaired {
            committedPairingRevocationGenerations[remoteKey] = attempt.revocationGeneration
            removeSavedPairingAttempt(attemptID, for: remoteKey)
        }
        await previous?.channel.close()
        if activeConnection?.id != sessionID {
            liveSessionIDs.remove(sessionID)
        }
        return AuthenticatedPeerSession(
            sessionID: sessionID,
            peerID: peerID,
            peerPublicKey: remoteKey,
            shortAuthenticationString: transport.shortAuthenticationString,
            wasNewlyPaired: wasNewlyPaired,
            sessionState: machine
        )
    }

    private func restorePreviousConnectionIfStillValid(
        _ previous: ActiveConnection?,
        replacing candidateSessionID: UUID,
        acceptedEpoch: UInt64
    ) {
        guard activeConnection?.id == candidateSessionID else {
            return
        }
        if let previous,
           liveSessionIDs.contains(previous.id),
           isServerEpochValid(acceptedEpoch),
           !isPeerRevoked(previous.peerPublicKey, since: previous.revocationGeneration) {
            activeConnection = previous
        } else {
            activeConnection = nil
        }
    }
}
