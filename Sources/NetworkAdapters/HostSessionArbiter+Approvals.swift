import CoreProtocol
import CryptoNoise
import Foundation

struct ConfirmedHandshakeContext: Sendable {
    let remoteKey: NoisePublicKey
    let routeContext: PeerRouteContext
    let expectedRevocationGeneration: UInt64
    let channel: any HostSessionWireChannel
}

struct HandshakeSlotPolicyState: Equatable, Sendable {
    let candidatePeerKey: NoisePublicKey
    let isListenerEpochValid: Bool
    let isRejectingNewSessionsForUpdate: Bool
    let isPeerRevoking: Bool
    let isPeerRevoked: Bool
    let confirmedPendingPeerKeys: Set<NoisePublicKey>
    let activePeerKey: NoisePublicKey?

    func evaluateAdmission() -> Result<Void, NetworkAdapterError> {
        guard isListenerEpochValid, !isRejectingNewSessionsForUpdate else {
            return .failure(.connectionClosed)
        }
        guard !isPeerRevoking, !isPeerRevoked else {
            return .failure(.unauthorizedPeer)
        }
        if confirmedPendingPeerKeys.contains(where: { $0 != candidatePeerKey }) {
            return .failure(.hostBusy)
        }
        if let activePeerKey, activePeerKey != candidatePeerKey {
            return .failure(.hostBusy)
        }
        return .success(())
    }
}

extension HostSessionArbiter {
    func trackAcceptedChannel(
        _ channel: any HostSessionWireChannel,
        listenerID: UUID,
        serverEpoch: UInt64 = 0
    ) -> UUID {
        let id = UUID()
        acceptedChannels[id] = TrackedAcceptedChannel(
            listenerID: listenerID,
            serverEpoch: serverEpoch,
            channel: channel
        )
        return id
    }

    func untrackAcceptedChannel(_ id: UUID) {
        acceptedChannels.removeValue(forKey: id)
    }

    func acceptedChannels(forListener listenerID: UUID) -> [UUID: any HostSessionWireChannel] {
        var result: [UUID: any HostSessionWireChannel] = [:]
        for (id, entry) in acceptedChannels where entry.listenerID == listenerID {
            result[id] = entry.channel
        }
        return result
    }

    func decrementActiveRevocation(for publicKey: NoisePublicKey) {
        let remaining = (activeRevocations[publicKey] ?? 1) - 1
        if remaining <= 0 {
            activeRevocations.removeValue(forKey: publicKey)
        } else {
            activeRevocations[publicKey] = remaining
        }
    }

    func isPeerActivelyRevoking(_ publicKey: NoisePublicKey) -> Bool {
        let hasRevokedSavePendingCleanup = pendingHandshakes.values.contains { attempt in
            attempt.peerPublicKey == publicKey
                && attempt.isPersistingPeer
                && (attempt.isInvalidated || isPeerRevoked(publicKey, since: attempt.revocationGeneration))
        }
        return (activeRevocations[publicKey] ?? 0) > 0
            || unsavedRevokeMarks.contains(publicKey)
            || hasRevokedSavePendingCleanup
    }

    func ensurePeerNotRevoking(_ publicKey: NoisePublicKey) throws(NetworkAdapterError) {
        guard !isPeerActivelyRevoking(publicKey) else {
            throw .unauthorizedPeer
        }
    }

    func isPeerRevoked(_ publicKey: NoisePublicKey, since generation: UInt64) -> Bool {
        (activeRevocations[publicKey] ?? 0) > 0 || (revocationGenerations[publicKey] ?? 0) != generation
    }

    func handshakeSlotPolicyState(
        for remoteKey: NoisePublicKey,
        listenerID: UUID,
        acceptedEpoch: UInt64,
        expectedRevocationGeneration: UInt64
    ) -> HandshakeSlotPolicyState {
        let confirmedPendingPeerKeys = Set(
            pendingHandshakes.values
                .filter { !$0.isInvalidated }
                .map(\.peerPublicKey)
        )
        return HandshakeSlotPolicyState(
            candidatePeerKey: remoteKey,
            isListenerEpochValid: isListenerEpochValid(listenerID: listenerID, epoch: acceptedEpoch),
            isRejectingNewSessionsForUpdate: isRejectingNewSessionsForUpdate,
            isPeerRevoking: isPeerActivelyRevoking(remoteKey),
            isPeerRevoked: isPeerRevoked(remoteKey, since: expectedRevocationGeneration),
            confirmedPendingPeerKeys: confirmedPendingPeerKeys,
            activePeerKey: activeConnection?.peerPublicKey
        )
    }

    func ensureHandshakeSlotAvailable(
        for remoteKey: NoisePublicKey,
        listenerID: UUID,
        acceptedEpoch: UInt64,
        expectedRevocationGeneration: UInt64
    ) throws(NetworkAdapterError) {
        let policy = handshakeSlotPolicyState(
            for: remoteKey,
            listenerID: listenerID,
            acceptedEpoch: acceptedEpoch,
            expectedRevocationGeneration: expectedRevocationGeneration
        )
        try policy.evaluateAdmission().get()
    }

    func withConfirmedHandshakeSlot(
        _ context: ConfirmedHandshakeContext,
        transport: inout TransportSession,
        body: (UUID, inout TransportSession) async throws(NetworkAdapterError) -> AuthenticatedPeerSession
    ) async throws(NetworkAdapterError) -> AuthenticatedPeerSession {
        do throws(NetworkAdapterError) {
            try await requireUnmarkedPeer(context.remoteKey)
            let attemptID = try reserveHandshakeSlot(
                for: context.remoteKey,
                on: context.channel,
                listenerID: context.routeContext.listenerID,
                acceptedEpoch: context.routeContext.acceptedEpoch,
                expectedRevocationGeneration: context.expectedRevocationGeneration
            )
            defer { releaseHandshakeSlot(attemptID) }
            try ensurePendingAttemptValid(attemptID)
            return try await body(attemptID, &transport)
        } catch {
            if error.isDecisionOfTheHost {
                await sendAuthenticatedFinalRejection(error.rejectionCode, transport: &transport, on: context.channel)
            }
            throw error
        }
    }

    func reserveHandshakeSlot(
        for remoteKey: NoisePublicKey,
        on channel: any HostSessionWireChannel,
        listenerID: UUID,
        acceptedEpoch: UInt64,
        expectedRevocationGeneration: UInt64
    ) throws(NetworkAdapterError) -> UUID {
        try ensureHandshakeSlotAvailable(
            for: remoteKey,
            listenerID: listenerID,
            acceptedEpoch: acceptedEpoch,
            expectedRevocationGeneration: expectedRevocationGeneration
        )
        let attemptID = UUID()
        pendingHandshakes[attemptID] = PendingHandshake(
            peerPublicKey: remoteKey,
            channel: channel,
            listenerID: listenerID,
            serverEpoch: acceptedEpoch,
            revocationGeneration: expectedRevocationGeneration,
            isPersistingPeer: false,
            isInvalidated: false,
            pendingMedia: nil
        )
        return attemptID
    }

    func ensurePendingAttemptValid(_ attemptID: UUID) throws(NetworkAdapterError) {
        guard !isRejectingNewSessionsForUpdate else {
            throw .connectionClosed
        }
        guard let attempt = pendingHandshakes[attemptID] else {
            throw .unauthorizedPeer
        }
        try ensureListenerEpochValid(listenerID: attempt.listenerID, epoch: attempt.serverEpoch)
        guard !attempt.isInvalidated,
              !isPeerRevoked(attempt.peerPublicKey, since: attempt.revocationGeneration) else {
            throw .unauthorizedPeer
        }
    }

    func invalidatePendingHandshakes(for publicKey: NoisePublicKey) -> [PendingHandshake] {
        var invalidated: [PendingHandshake] = []
        for (id, attempt) in pendingHandshakes where attempt.peerPublicKey == publicKey {
            invalidated.append(attempt)
            pendingHandshakes[id]?.isInvalidated = true
            pendingHandshakes[id]?.pendingMedia = nil
            activeApprovalTasks.removeValue(forKey: id)?.cancel()
        }
        return invalidated
    }

    func closeRevokedChannel(
        _ channel: any HostSessionWireChannel,
        reason: RevokeSessionReason,
        transport: TransportSession?
    ) async {
        if var transport,
           let payload = try? ControlMessage.revokeSession(reason: reason).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload),
           let ciphertext = try? transport.encrypt(frame.encode()) {
            await channel.closeWithFinalFrame(ciphertext)
        } else {
            await channel.close()
        }
    }

    func invalidatePendingHandshakes(
        forListener listenerID: UUID,
        beforeEpoch: UInt64? = nil
    ) -> [any HostSessionWireChannel] {
        var channels: [any HostSessionWireChannel] = []
        for (id, var attempt) in pendingHandshakes where attempt.listenerID == listenerID {
            if let beforeEpoch, attempt.serverEpoch >= beforeEpoch {
                continue
            }
            attempt.isInvalidated = true
            pendingHandshakes[id] = attempt
            activeApprovalTasks.removeValue(forKey: id)?.cancel()
            channels.append(attempt.channel)
        }
        return channels
    }

    public func endPairing() async {
        pairingOfferGeneration &+= 1
        let owner = PairingTicketOwnerGeneration(ownerID: arbiterID, generation: pairingOfferGeneration)
        activePairingOfferID = nil
        cancelAllApprovalTasks()
        await pairingRegistry.invalidateActiveTickets(owner: owner)
    }

    func issuePairingOffer(
        mode: PairingChannelMode,
        ttlSeconds: Int64,
        preSharedKey: NoisePreSharedKey
    ) async -> PairingTicket {
        pairingOfferGeneration &+= 1
        let offerGeneration = pairingOfferGeneration
        let owner = PairingTicketOwnerGeneration(ownerID: arbiterID, generation: offerGeneration)
        activePairingOfferID = nil
        cancelAllApprovalTasks()
        let ticket = await pairingRegistry.issueTicket(
            mode: mode,
            nowUnixSeconds: clock(),
            ttlSeconds: ttlSeconds,
            preSharedKey: preSharedKey,
            owner: owner
        )
        if pairingOfferGeneration == offerGeneration {
            activePairingOfferID = ticket.offerID
        } else {
            await pairingRegistry.invalidateActiveTicket(matchingOfferID: ticket.offerID)
        }
        return ticket
    }

    public func invalidatePairingOffer(offerID: UUID) async {
        if activePairingOfferID == offerID {
            pairingOfferGeneration &+= 1
            activePairingOfferID = nil
            cancelAllApprovalTasks()
        }
        await pairingRegistry.invalidateActiveTicket(matchingOfferID: offerID)
    }

    func cancelAllApprovalTasks() {
        let tasks = Array(activeApprovalTasks.values)
        activeApprovalTasks.removeAll()
        for task in tasks {
            task.cancel()
        }
    }

    func awaitManualSASConfirmation(
        attemptID: UUID,
        ticket: PairingTicket,
        sas: String,
        on channel: any HostSessionWireChannel
    ) async -> Bool {
        let remainingSeconds = pairingRegistry.secondsLeft(of: ticket, nowUnixSeconds: clock())
        guard remainingSeconds > 0,
              activePairingOfferID == ticket.offerID,
              pairingRegistry.isOfferCurrent(ticket.offerID) else {
            return false
        }
        let request = ManualSASRequest(
            ticketID: ticket.ticketID,
            attemptID: attemptID,
            shortAuthenticationString: sas
        )
        let expectedOfferGeneration = pairingOfferGeneration
        let verifier = manualSASVerifier
        let approved = await runTimedApprovalTask(
            attemptID: attemptID,
            remainingSeconds: remainingSeconds,
            on: channel
        ) {
            await verifier(request)
        }
        return approved
            && pairingOfferGeneration == expectedOfferGeneration
            && pairingRegistry.isOfferCurrent(ticket.offerID)
    }

    func awaitQuickTunnelApproval(
        attemptID: UUID,
        ticket: PairingTicket,
        peerName: String,
        sas: String,
        on channel: any HostSessionWireChannel
    ) async -> Bool {
        let remainingSeconds = pairingRegistry.secondsLeft(of: ticket, nowUnixSeconds: clock())
        guard remainingSeconds > 0,
              activePairingOfferID == ticket.offerID,
              pairingRegistry.isOfferCurrent(ticket.offerID) else {
            return false
        }
        let request = QuickTunnelApprovalRequest(
            ticketID: ticket.ticketID,
            attemptID: attemptID,
            peerName: peerName,
            shortAuthenticationString: sas
        )
        let expectedOfferGeneration = pairingOfferGeneration
        let verifier = quickTunnelApprovalVerifier
        let approved = await runTimedApprovalTask(
            attemptID: attemptID,
            remainingSeconds: remainingSeconds,
            on: channel
        ) {
            await verifier(request)
        }
        return approved
            && pairingOfferGeneration == expectedOfferGeneration
            && pairingRegistry.isOfferCurrent(ticket.offerID)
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

    func evictSessions(for publicKey: NoisePublicKey) -> [ActiveConnection] {
        var matchingIDs = displacedConnections.values
            .filter { $0.peerPublicKey == publicKey }
            .map(\.id)
        if let activeConnection, activeConnection.peerPublicKey == publicKey {
            matchingIDs.append(activeConnection.id)
        }
        return matchingIDs.flatMap(evictTrackedSessionSynchronously)
    }

    func disconnectSessionIfTracked(_ sessionID: UUID) async {
        let sessionsToClose = evictTrackedSessionSynchronously(sessionID)
        for session in sessionsToClose {
            await session.mediaSender?.closeMedia()
            await session.channel.close()
        }
    }

    func evictTrackedSessionSynchronously(_ sessionID: UUID) -> [ActiveConnection] {
        stopHeartbeatLoop(for: sessionID)
        stopControlWriter(for: sessionID, cause: .connectionClosed)
        stopFrameDispatchLoop(for: sessionID)
        liveSessionIDs.remove(sessionID)
        var sessionsToClose: [ActiveConnection] = []
        if let active = activeConnection, active.id == sessionID {
            activeConnection = nil
            sessionsToClose.append(active)
        }
        if let displaced = displacedConnections.removeValue(forKey: sessionID) {
            resumeDisplacementWaiters(for: sessionID)
            sessionsToClose.append(displaced)
        }
        return sessionsToClose
    }

    private func runTimedApprovalTask(
        attemptID: UUID,
        remainingSeconds: Int64,
        on channel: any HostSessionWireChannel,
        operation: @escaping @Sendable () async -> Bool
    ) async -> Bool {
        let verifierTask = Task<Bool, Never> {
            await operation()
        }
        activeApprovalTasks[attemptID] = verifierTask
        defer {
            activeApprovalTasks.removeValue(forKey: attemptID)
        }
        await channel.setDisconnectHandler {
            verifierTask.cancel()
        }
        let expiryTask = Task { [waitClock] in
            do {
                try await waitClock.sleepUntil(waitClock.now() + .seconds(remainingSeconds))
                verifierTask.cancel()
            } catch {
                return
            }
        }
        let approved = await verifierTask.value
        expiryTask.cancel()
        await expiryTask.value
        await channel.setDisconnectHandler(nil)
        return approved && !verifierTask.isCancelled
    }
}
