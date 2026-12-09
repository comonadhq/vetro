import CoreProtocol
import CryptoNoise
import Foundation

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
        on channel: any HostSessionWireChannel,
        listenerID: UUID,
        acceptedEpoch: UInt64,
        expectedRevocationGeneration: UInt64
    ) throws(NetworkAdapterError) -> UUID {
        try ensureListenerEpochValid(listenerID: listenerID, epoch: acceptedEpoch)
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
            listenerID: listenerID,
            serverEpoch: acceptedEpoch,
            revocationGeneration: expectedRevocationGeneration,
            isPersistingPeer: false,
            isInvalidated: false,
            postReadyTransport: nil
        )
        return attemptID
    }

    func ensurePendingAttemptValid(_ attemptID: UUID) throws(NetworkAdapterError) {
        guard let attempt = pendingHandshakes[attemptID] else {
            throw .unauthorizedPeer
        }
        try ensureListenerEpochValid(listenerID: attempt.listenerID, epoch: attempt.serverEpoch)
        guard !attempt.isInvalidated,
              !isPeerRevoked(attempt.peerPublicKey, since: attempt.revocationGeneration) else {
            throw .unauthorizedPeer
        }
    }

    func invalidatePendingHandshakes(for publicKey: NoisePublicKey) -> [InvalidatedPendingHandshake] {
        var invalidated: [InvalidatedPendingHandshake] = []
        for (id, var attempt) in pendingHandshakes where attempt.peerPublicKey == publicKey {
            let transport = attempt.postReadyTransport
            attempt.isInvalidated = true
            attempt.postReadyTransport = nil
            pendingHandshakes[id] = attempt
            activeApprovalTasks.removeValue(forKey: id)?.cancel()
            invalidated.append(InvalidatedPendingHandshake(channel: attempt.channel, postReadyTransport: transport))
        }
        return invalidated
    }

    func takePostReadyTransport(for attemptID: UUID) -> TransportSession? {
        guard var attempt = pendingHandshakes[attemptID], let transport = attempt.postReadyTransport else {
            return nil
        }
        attempt.postReadyTransport = nil
        pendingHandshakes[attemptID] = attempt
        return transport
    }

    func closeInvalidatedPendingHandshake(_ pending: InvalidatedPendingHandshake, reason: RevokeSessionReason) async {
        if var controlTransport = pending.postReadyTransport {
            await sendEncryptedRevocationAndClose(
                reason: reason,
                transport: &controlTransport,
                on: pending.channel
            )
        } else {
            await pending.channel.close()
        }
    }

    func sendEncryptedRevocationAndClose(
        reason: RevokeSessionReason,
        transport: inout TransportSession,
        on channel: any HostSessionWireChannel
    ) async {
        if let payload = try? ControlMessage.revokeSession(reason: reason).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload),
           let ciphertext = try? transport.encrypt(frame.encode()) {
            try? await channel.sendEncryptedFrame(ciphertext)
        }
        await channel.closeGracefully()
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
        let approved = await runTimedApprovalTask(
            attemptID: attemptID,
            remainingSeconds: remainingSeconds,
            on: channel
        ) {
            await verifier(request)
        }
        if activeManualOfferID == ticket.offerID {
            activeManualOfferID = nil
        }
        return approved && pairingOfferGeneration == expectedOfferGeneration
    }

    func awaitQuickTunnelApproval(
        attemptID: UUID,
        ticket: PairingTicket,
        peerName: String,
        sas: String,
        on channel: any HostSessionWireChannel
    ) async -> Bool {
        let remainingSeconds = ticket.expiresAtUnixSeconds - clock()
        guard remainingSeconds > 0 else {
            return false
        }
        let request = QuickTunnelApprovalRequest(
            attemptID: attemptID,
            peerName: peerName,
            shortAuthenticationString: sas
        )
        let verifier = quickTunnelApprovalVerifier
        return await runTimedApprovalTask(
            attemptID: attemptID,
            remainingSeconds: remainingSeconds,
            on: channel
        ) {
            await verifier(request)
        }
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

    func disconnectDisplacedSessions(for publicKey: NoisePublicKey) async {
        let matchingIDs = displacedConnections.values
            .filter { $0.peerPublicKey == publicKey }
            .map(\.id)
        var sessionsToClose: [ActiveConnection] = []
        for sessionID in matchingIDs {
            sessionsToClose.append(contentsOf: evictTrackedSessionSynchronously(sessionID))
        }
        for session in sessionsToClose {
            await session.mediaSender?.closeMedia()
            await session.channel.close()
        }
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
        return approved && !verifierTask.isCancelled
    }
}
