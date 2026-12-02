import CoreProtocol
import CryptoNoise
import Foundation
import Network
import TransportCore

extension HostQuicServer {
    func handleIncomingConnection(_ connection: NWConnection, acceptedEpoch: UInt64) async {
        guard let channel = await prepareIncomingChannel(connection, acceptedEpoch: acceptedEpoch) else {
            return
        }
        let remoteAddress = remoteAddressExtractor(connection)
        guard let session = await authenticateOrRejectIncoming(
            on: channel,
            remoteAddress: remoteAddress,
            acceptedEpoch: acceptedEpoch
        ) else {
            await channel.close()
            return
        }
        guard let active = activeConnection, active.channel === channel else {
            return
        }
        await runActiveSessionLoop(session: session, active: active, channel: channel)
    }

    private func prepareIncomingChannel(
        _ connection: NWConnection,
        acceptedEpoch: UInt64
    ) async -> QuicStreamChannel? {
        guard isServerEpochValid(acceptedEpoch) else {
            abortUnstartedConnection(connection)
            return nil
        }
        let connectionID = UUID()
        connectingConnections[connectionID] = connection
        do {
            try await waitUntilConnectionReady(connection, queue: queue)
        } catch {
            connectingConnections.removeValue(forKey: connectionID)
            connection.cancel()
            return nil
        }
        connectingConnections.removeValue(forKey: connectionID)
        guard isServerEpochValid(acceptedEpoch) else {
            connection.cancel()
            return nil
        }
        return QuicStreamChannel(connection: connection)
    }

    private func authenticateOrRejectIncoming(
        on channel: QuicStreamChannel,
        remoteAddress: String?,
        acceptedEpoch: UInt64
    ) async -> AuthenticatedPeerSession? {
        do {
            return try await authenticatePeer(
                on: channel,
                remoteAddress: remoteAddress,
                acceptedEpoch: acceptedEpoch
            )
        } catch {
            if isServerEpochValid(acceptedEpoch),
               let rejectionData = try? HandshakeServerResponse.rejected(error.rejectionCode).encode() {
                try? await channel.sendRaw(rejectionData)
            }
            return nil
        }
    }

    private func runActiveSessionLoop(
        session: AuthenticatedPeerSession,
        active: ActiveConnection,
        channel: QuicStreamChannel
    ) async {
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
        remoteAddress: String?,
        acceptedEpoch: UInt64
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession? {
        try ensureServerEpochValid(acceptedEpoch)
        let channelID = UUID()
        acceptedChannels[channelID] = channel
        defer { acceptedChannels.removeValue(forKey: channelID) }

        let clientMessage = try await channel.readClientHandshake()
        try ensureServerEpochValid(acceptedEpoch)

        let routeContext = try await authorizeTailscalePeer(
            remoteAddress: remoteAddress,
            acceptedEpoch: acceptedEpoch,
            channelID: channelID,
            on: channel
        )

        switch clientMessage {
        case let .pairing(ticketID, noiseMessage1):
            return try await authenticatePairingPeer(
                ticketID: ticketID,
                noiseMessage1: noiseMessage1,
                routeContext: routeContext,
                on: channel
            )
        case let .reconnect(noiseMessage1):
            return try await authenticateReconnectPeer(
                noiseMessage1: noiseMessage1,
                routeContext: routeContext,
                on: channel
            )
        case let .probe(noiseMessage1):
            try await authenticateProbePeer(
                noiseMessage1: noiseMessage1,
                routeContext: routeContext,
                on: channel
            )
            return nil
        }
    }

    func authenticatePairingPeer(
        ticketID: Data,
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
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
            acceptedEpoch: routeContext.acceptedEpoch,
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
            responderResult: responderResult,
            routeContext: routeContext,
            transport: &transport,
            on: channel
        )
    }

    func persistAndInstallPairedPeer(
        attemptID: UUID,
        responderResult: ResponderHandshakeOutput,
        routeContext: PeerRouteContext,
        transport: inout TransportSession,
        on channel: QuicStreamChannel
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        guard let attemptRevocationGeneration = pendingHandshakes[attemptID]?.revocationGeneration else {
            throw .unauthorizedPeer
        }
        let wasAlreadyPaired = try await peerStore.containsPeer(publicKey: remoteKey)
        try ensurePendingAttemptValid(attemptID)
        try ensureTailscalePolicyAllows(routeContext)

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
                routeContext: routeContext,
                transport: &transport,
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
        routeContext: PeerRouteContext,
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
            acceptedEpoch: routeContext.acceptedEpoch,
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
            routeContext: routeContext,
            transport: &transport,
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
        guard remainingSeconds > 0, activeManualOfferID == ticket.offerID else {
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
            if activeManualOfferID == ticket.offerID {
                activeManualOfferID = nil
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
}
