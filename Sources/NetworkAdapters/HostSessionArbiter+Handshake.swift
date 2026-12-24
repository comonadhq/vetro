import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

private extension PeerRouteContext {
    var tailnetNodeID: TailnetStableNodeID? {
        tailscalePeerIdentity.flatMap { try? TailnetStableNodeID(validating: $0.nodeID) }
    }
}

extension HostSessionArbiter {
    func requireUnmarkedPeer(_ publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        try ensurePeerNotRevoking(publicKey)
        guard try await revokeMarkStore.loadMarks().contains(publicKey) == false else {
            throw .unauthorizedPeer
        }
    }

    func authenticateClientMessage(
        _ clientMessage: HandshakeClientMessage,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel,
        mediaHooks: MediaRegistrationHooks = .none
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession? {
        try ensureListenerEpochValid(listenerID: routeContext.listenerID, epoch: routeContext.acceptedEpoch)
        guard !isRejectingNewSessionsForUpdate else {
            throw .connectionClosed
        }
        switch clientMessage {
        case let .pairing(ticketID, noiseMessage1):
            let ticket = try await pairingRegistry.consume(ticketID: ticketID, nowUnixSeconds: clock())
            await sessionEventHandler?(.pairingStarted(offerID: ticket.offerID))
            do throws(NetworkAdapterError) {
                return try await authenticatePairingPeer(
                    ticket: ticket,
                    noiseMessage1: noiseMessage1,
                    routeContext: routeContext,
                    on: channel,
                    mediaRegistrar: mediaHooks.sessionRegistrar
                )
            } catch {
                await sessionEventHandler?(.pairingFailed(offerID: ticket.offerID))
                throw error
            }
        case let .reconnect(noiseMessage1):
            return try await authenticateReconnectPeer(
                noiseMessage1: noiseMessage1,
                routeContext: routeContext,
                on: channel,
                mediaRegistrar: mediaHooks.sessionRegistrar
            )
        case let .probe(noiseMessage1):
            try await authenticateProbePeer(
                noiseMessage1: noiseMessage1,
                routeContext: routeContext,
                on: channel,
                mediaProbeRegistrar: mediaHooks.probeRegistrar
            )
            return nil
        case let .powerAction(noiseMessage1):
            try await authenticatePowerActionPeer(
                noiseMessage1: noiseMessage1,
                routeContext: routeContext,
                on: channel
            )
            return nil
        }
    }

    private func authenticatePairingPeer(
        ticket: PairingTicket,
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel,
        mediaRegistrar: MediaSubsessionRegistrar?
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let responderResult = try runArbiterNoiseHandshake(
            pattern: .ikPSK2,
            preSharedKey: ticket.preSharedKey,
            noiseMessage1: noiseMessage1,
            deriveMediaSubsession: mediaRegistrar != nil
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        let attemptRevocationGeneration = revocationGenerations[remoteKey] ?? 0
        do throws(NetworkAdapterError) {
            try await requireUnmarkedPeer(remoteKey)
            try ensureHandshakeSlotAvailable(
                for: remoteKey,
                listenerID: routeContext.listenerID,
                acceptedEpoch: routeContext.acceptedEpoch,
                expectedRevocationGeneration: attemptRevocationGeneration
            )
        } catch {
            if error == .unauthorizedPeer || error == .hostBusy {
                await sendAuthenticatedPreConfirmRejection(error.rejectionCode, responder: responderResult, on: channel)
            }
            throw error
        }

        var transport = try await sendMessage2AndConfirm(responder: responderResult, on: channel)
        let confirmedContext = ConfirmedHandshakeContext(
            remoteKey: remoteKey,
            routeContext: routeContext,
            expectedRevocationGeneration: attemptRevocationGeneration,
            channel: channel
        )
        return try await withConfirmedHandshakeSlot(
            confirmedContext,
            transport: &transport
        ) { attemptID, session throws(NetworkAdapterError) in
            try await verifyPairingApprovals(
                attemptID: attemptID,
                ticket: ticket,
                responderResult: responderResult,
                routeContext: routeContext,
                on: channel
            )
            let persistContext = PairingPersistContext(
                attemptID: attemptID,
                responderResult: responderResult,
                routeContext: routeContext,
                channel: channel,
                mediaRegistrar: mediaRegistrar
            )
            return try await persistAndInstallPairedPeer(persistContext, transport: &session)
        }
    }

    private struct PairingPersistContext: Sendable {
        let attemptID: UUID
        let responderResult: ResponderHandshakeOutput
        let routeContext: PeerRouteContext
        let channel: any HostSessionWireChannel
        let mediaRegistrar: MediaSubsessionRegistrar?
    }

    private func verifyPairingApprovals(
        attemptID: UUID,
        ticket: PairingTicket,
        responderResult: ResponderHandshakeOutput,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) {
        defer {
            if activePairingOfferID == ticket.offerID {
                activePairingOfferID = nil
            }
            pairingRegistry.retireOffer(offerID: ticket.offerID)
        }
        guard activePairingOfferID == ticket.offerID, pairingRegistry.isOfferCurrent(ticket.offerID) else {
            throw supersededOfferRejectionError(ticket: ticket, routeContext: routeContext)
        }
        let sas = responderResult.transport.shortAuthenticationString
        if ticket.mode.requiresManualSASConfirmation {
            let confirmed = await awaitManualSASConfirmation(
                attemptID: attemptID,
                ticket: ticket,
                sas: sas,
                on: channel
            )
            guard confirmed else {
                throw .manualVerificationDenied
            }
            try ensurePendingAttemptValid(attemptID)
        }
        if routeContext.requiresQuickTunnelApproval {
            let peerName = parseNoiseClientName(from: responderResult.clientPayload) ?? "Paired Client"
            let approved = await awaitQuickTunnelApproval(
                attemptID: attemptID,
                ticket: ticket,
                peerName: peerName,
                sas: sas,
                on: channel
            )
            guard approved else {
                throw .quickTunnelApprovalDenied
            }
            try ensurePendingAttemptValid(attemptID)
        }
    }

    private func supersededOfferRejectionError(
        ticket: PairingTicket,
        routeContext: PeerRouteContext
    ) -> NetworkAdapterError {
        if ticket.mode.requiresManualSASConfirmation {
            return .manualVerificationDenied
        }
        if routeContext.requiresQuickTunnelApproval {
            return .quickTunnelApprovalDenied
        }
        return .pairingNotActive
    }

    private func persistAndInstallPairedPeer(
        _ context: PairingPersistContext,
        transport: inout TransportSession
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let attemptID = context.attemptID
        let responderResult = context.responderResult
        let routeContext = context.routeContext
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        guard let attemptRevocationGeneration = pendingHandshakes[attemptID]?.revocationGeneration else {
            throw .unauthorizedPeer
        }
        let wasAlreadyPaired = try await peerStore.containsPeer(publicKey: remoteKey)
        try ensurePendingAttemptValid(attemptID)

        let peerID = String(remoteKey.hexString.prefix(16))
        let peerName = parseNoiseClientName(from: responderResult.clientPayload) ?? "Paired Client"
        let peer = PairedPeer(
            id: peerID,
            name: peerName,
            publicKey: remoteKey,
            pairedAtUnixSeconds: clock(),
            tailnetNodeID: routeContext.tailnetNodeID
        )
        pendingHandshakes[attemptID]?.isPersistingPeer = true
        beginInFlightPairingSave(for: remoteKey)
        defer { endInFlightPairingSave(for: remoteKey) }
        try await writeTailnetNodeID(of: routeContext) { () async throws(NetworkAdapterError) in
            try await peerStore.savePeer(peer)
        }
        do throws(NetworkAdapterError) {
            try ensurePendingAttemptValid(attemptID)
            activeSavedPairingAttempts[remoteKey, default: [:]][attemptID] = attemptRevocationGeneration
            let installRequest = SessionInstallRequest(
                attemptID: attemptID,
                peerID: peerID,
                routeContext: routeContext,
                channel: context.channel,
                mediaRegistrar: context.mediaRegistrar,
                mediaSubsession: responderResult.mediaSubsession
            )
            return try await installActiveSession(installRequest, transport: &transport)
        } catch {
            await rollbackPeerSave(
                attemptID: attemptID,
                remoteKey: remoteKey,
                attemptRevocationGeneration: attemptRevocationGeneration,
                wasAlreadyPaired: wasAlreadyPaired
            )
            throw error
        }
    }

    private func rollbackPeerSave(
        attemptID: UUID,
        remoteKey: NoisePublicKey,
        attemptRevocationGeneration: UInt64,
        wasAlreadyPaired: Bool
    ) async {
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
        await notifyPairingRollbackCompleted(for: remoteKey)
    }

    private func authenticateReconnectPeer(
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel,
        mediaRegistrar: MediaSubsessionRegistrar?
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        let responderResult = try runArbiterNoiseHandshake(
            pattern: .ik,
            preSharedKey: nil,
            noiseMessage1: noiseMessage1,
            deriveMediaSubsession: mediaRegistrar != nil
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        let expectedRevocationGeneration = revocationGenerations[remoteKey] ?? 0
        do throws(NetworkAdapterError) {
            try await requireUnmarkedPeer(remoteKey)
            let peers = try await peerStore.loadPeers()
            let allowedKeys = peers.compactMap { try? $0.noisePublicKey() }
            guard responderResult.transport.isRemoteStaticAuthorized(in: allowedKeys) else {
                throw .unauthorizedPeer
            }
            try ensureHandshakeSlotAvailable(
                for: remoteKey,
                listenerID: routeContext.listenerID,
                acceptedEpoch: routeContext.acceptedEpoch,
                expectedRevocationGeneration: expectedRevocationGeneration
            )
        } catch {
            if error == .unauthorizedPeer || error == .hostBusy {
                await sendAuthenticatedPreConfirmRejection(error.rejectionCode, responder: responderResult, on: channel)
            }
            throw error
        }

        var transport = try await sendMessage2AndConfirm(responder: responderResult, on: channel)
        let confirmedContext = ConfirmedHandshakeContext(
            remoteKey: remoteKey,
            routeContext: routeContext,
            expectedRevocationGeneration: expectedRevocationGeneration,
            channel: channel
        )
        return try await withConfirmedHandshakeSlot(
            confirmedContext,
            transport: &transport
        ) { attemptID, session throws(NetworkAdapterError) in
            try await saveTailnetNodeID(
                of: remoteKey,
                routeContext: routeContext,
                attemptID: attemptID,
                revocationGeneration: expectedRevocationGeneration
            )
            let peerID = String(remoteKey.hexString.prefix(16))
            let request = SessionInstallRequest(
                attemptID: attemptID,
                peerID: peerID,
                routeContext: routeContext,
                channel: channel,
                mediaRegistrar: mediaRegistrar,
                mediaSubsession: responderResult.mediaSubsession
            )
            return try await installActiveSession(request, transport: &session)
        }
    }

    private func sendMessage2AndConfirm(
        responder: ResponderHandshakeOutput,
        on channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) -> TransportSession {
        let message2Bytes = try HandshakeServerResponse.accepted(noiseMessage2: responder.message2).encode()
        try await channel.sendHandshakeBytes(message2Bytes)
        var transport = responder.transport
        let confirmationBytes = try await readBoundedHandshakeConfirmation(from: channel)
        try verifyClientHandshakeConfirmationBytes(confirmationBytes, transport: &transport)
        return transport
    }

    private func saveTailnetNodeID(
        of remoteKey: NoisePublicKey,
        routeContext: PeerRouteContext,
        attemptID: UUID,
        revocationGeneration: UInt64
    ) async throws(NetworkAdapterError) {
        guard let nodeID = routeContext.tailnetNodeID else {
            return
        }
        guard !isPeerRevoked(remoteKey, since: revocationGeneration) else {
            throw .unauthorizedPeer
        }
        try await writeTailnetNodeID(of: routeContext) { () async throws(NetworkAdapterError) in
            try await peerStore.updateTailnetNodeID(nodeID, ofPeerWith: remoteKey)
        }
        guard isPeerRevoked(remoteKey, since: revocationGeneration) else {
            return
        }
        await rollbackPeerSave(
            attemptID: attemptID,
            remoteKey: remoteKey,
            attemptRevocationGeneration: revocationGeneration,
            wasAlreadyPaired: true
        )
        throw .unauthorizedPeer
    }

    private func authenticateProbePeer(
        noiseMessage1: Data,
        routeContext: PeerRouteContext,
        on channel: any HostSessionWireChannel,
        mediaProbeRegistrar: MediaProbeRegistrar?
    ) async throws(NetworkAdapterError) {
        let responderResult = try runArbiterNoiseHandshake(
            pattern: .ik,
            preSharedKey: nil,
            noiseMessage1: noiseMessage1,
            deriveMediaSubsession: mediaProbeRegistrar != nil
        )
        let remoteKey = responderResult.transport.remoteStaticPublicKey
        let expectedRevocationGeneration = revocationGenerations[remoteKey] ?? 0
        do throws(NetworkAdapterError) {
            try await requireUnmarkedPeer(remoteKey)
            let peers = try await peerStore.loadPeers()
            let allowedKeys = peers.compactMap { try? $0.noisePublicKey() }
            guard responderResult.transport.isRemoteStaticAuthorized(in: allowedKeys) else {
                throw .unauthorizedPeer
            }
            try ensureListenerEpochValid(listenerID: routeContext.listenerID, epoch: routeContext.acceptedEpoch)
            guard !isRejectingNewSessionsForUpdate else {
                throw .connectionClosed
            }
            try ensureTailscalePolicyAllows(routeContext)
            guard !isPeerRevoked(remoteKey, since: expectedRevocationGeneration) else {
                throw .unauthorizedPeer
            }
        } catch {
            if error == .unauthorizedPeer {
                await sendAuthenticatedPreConfirmRejection(.unauthorizedPeer, responder: responderResult, on: channel)
            }
            throw error
        }

        let message2Bytes = try HandshakeServerResponse.accepted(noiseMessage2: responderResult.message2).encode()
        try await channel.sendHandshakeBytes(message2Bytes)

        var transport = responderResult.transport
        let confirmationBytes = try await readBoundedHandshakeConfirmation(from: channel)
        try verifyClientHandshakeConfirmationBytes(confirmationBytes, transport: &transport)
        try ensureListenerEpochValid(listenerID: routeContext.listenerID, epoch: routeContext.acceptedEpoch)
        guard !isRejectingNewSessionsForUpdate else {
            throw .connectionClosed
        }
        try ensureTailscalePolicyAllows(routeContext)
        guard !isPeerRevoked(remoteKey, since: expectedRevocationGeneration) else {
            await sendAuthenticatedFinalRejection(.unauthorizedPeer, transport: &transport, on: channel)
            throw .unauthorizedPeer
        }
        if let mediaProbeRegistrar {
            guard let subsession = responderResult.mediaSubsession else {
                throw .noise(.invalidHandshakeState)
            }
            try await mediaProbeRegistrar(subsession)
        }
        let readyBytes = try encodeServerHandshakeReady(transport: &transport)
        try await channel.sendHandshakeBytes(readyBytes)
    }

    func readBoundedHandshakeConfirmation(
        from channel: any HostSessionWireChannel
    ) async throws(NetworkAdapterError) -> Data {
        let lifetime = CompositeSocketLifetime()
        lifetime.register(
            abort: { Task { await channel.close() } },
            waitForClosure: { await channel.close() }
        )
        let confirmation = try await withSocketDeadline(
            deadlineFromNow(seconds: handshakeTimeoutSeconds),
            lifetime: lifetime
        ) {
            try await channel.readHandshakeConfirmation()
        }
        guard confirmation.count <= HandshakeConfirmation.maxConfirmationCiphertextBytes else {
            throw .messageTooLarge(
                maxBytes: HandshakeConfirmation.maxConfirmationCiphertextBytes,
                actual: confirmation.count
            )
        }
        return confirmation
    }

    func sendAuthenticatedPreConfirmRejection(
        _ code: HandshakeRejectionCode,
        responder: ResponderHandshakeOutput,
        expectedClientTag: Data = HandshakeConfirmation.clientTag,
        on channel: any HostSessionWireChannel
    ) async {
        guard let message2Bytes = try? HandshakeServerResponse.accepted(noiseMessage2: responder.message2).encode()
        else {
            await channel.close()
            return
        }
        do {
            try await channel.sendHandshakeBytes(message2Bytes)
            var transport = responder.transport
            let confirmationBytes = try await readBoundedHandshakeConfirmation(from: channel)
            try verifyClientHandshakeConfirmationBytes(
                confirmationBytes,
                expectedTag: expectedClientTag,
                transport: &transport
            )
            await sendAuthenticatedFinalRejection(code, transport: &transport, on: channel)
        } catch {
            await channel.close()
        }
    }

    func sendAuthenticatedFinalRejection(
        _ code: HandshakeRejectionCode,
        transport: inout TransportSession,
        on channel: any HostSessionWireChannel
    ) async {
        if let bytes = try? encodeServerAuthenticatedRejection(code, transport: &transport) {
            try? await channel.sendHandshakeBytes(bytes)
        }
        await channel.close()
    }
}
