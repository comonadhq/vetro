import CoreProtocol
import CryptoNoise
import Foundation

extension HostSessionArbiter {
    public func applyPendingRevokeMarks() async throws(NetworkAdapterError) {
        let markedKeys = try await revokeMarkStore.loadMarks().filter {
            activePeerRevokeCalls[$0] == nil
        }
        try await revokePeers(markedKeys, reason: .peerRevoked, persistMarkFirst: false)
    }

    func setPairingRollbackObserverForTesting(
        _ observer: (@Sendable (NoisePublicKey) async -> Void)?
    ) {
        pairingRollbackObserver = observer
    }

    func setRevokeWaitObserverForTesting(
        _ observer: (@Sendable (NoisePublicKey) async -> Void)?
    ) {
        revokeWaitObserver = observer
    }

    func notifyPairingRollbackCompleted(for publicKey: NoisePublicKey) async {
        await pairingRollbackObserver?(publicKey)
    }

    func beginInFlightPairingSave(for publicKey: NoisePublicKey) {
        inFlightPairingSaves[publicKey, default: 0] += 1
    }

    func endInFlightPairingSave(for publicKey: NoisePublicKey) {
        let remaining = (inFlightPairingSaves[publicKey] ?? 1) - 1
        if remaining <= 0 {
            inFlightPairingSaves.removeValue(forKey: publicKey)
            if let waiters = inFlightPairingSaveWaiters.removeValue(forKey: publicKey) {
                for continuation in waiters.values {
                    continuation.resume()
                }
            }
        } else {
            inFlightPairingSaves[publicKey] = remaining
        }
    }

    func revokePeers(
        _ publicKeys: [NoisePublicKey],
        reason: RevokeSessionReason,
        persistMarkFirst: Bool
    ) async throws(NetworkAdapterError) {
        var sessions: [ActiveConnection] = []
        var attempts: [PendingHandshake] = []
        for publicKey in publicKeys {
            activePeerRevokeCalls[publicKey, default: 0] += 1
            activeRevocations[publicKey, default: 0] += 1
            committedPairingRevocationGenerations.removeValue(forKey: publicKey)
            activeSavedPairingAttempts.removeValue(forKey: publicKey)
            revocationGenerations[publicKey, default: 0] &+= 1
            sessions += evictSessions(for: publicKey)
            attempts += invalidatePendingHandshakes(for: publicKey)
        }
        let busy = inFlightControlSends
        await endWordLine { publicKeys.contains($0.peerPublicKey) }
        for session in sessions {
            let transport = busy.contains(session.id) ? nil : session.transport
            await closeRevokedChannel(session.channel, reason: reason, transport: transport)
            await session.mediaSender?.closeMedia()
        }
        for attempt in attempts {
            await closeRevokedChannel(attempt.channel, reason: reason, transport: attempt.pendingMedia?.transport)
            await attempt.pendingMedia?.rollback()
        }
        var remaining = publicKeys[...]
        defer {
            for publicKey in remaining { endPeerRevokeCall(for: publicKey) }
        }
        while let publicKey = remaining.popFirst() {
            defer { endPeerRevokeCall(for: publicKey) }
            if persistMarkFirst {
                unsavedRevokeMarks.insert(publicKey)
            }
            try await waitForRevokeMarkClear(for: publicKey)
            if persistMarkFirst {
                try await revokeMarkStore.saveMark(for: publicKey)
            }
            unsavedRevokeMarks.remove(publicKey)
            try await waitForInFlightPairingSaves(for: publicKey)
            try await peerStore.revokePeer(publicKey: publicKey)
            committedPairingRevocationGenerations.removeValue(forKey: publicKey)
            activeSavedPairingAttempts.removeValue(forKey: publicKey)
            revocationGenerations[publicKey, default: 0] &+= 1
            if activePeerRevokeCalls[publicKey] == 1 {
                try await clearDurableRevokeMark(for: publicKey)
            }
        }
    }

    private func waitForInFlightPairingSaves(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        while (inFlightPairingSaves[publicKey] ?? 0) > 0 {
            if Task.isCancelled {
                throw .connectionClosed
            }
            let waiterID = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if (inFlightPairingSaves[publicKey] ?? 0) == 0 || Task.isCancelled {
                        continuation.resume()
                    } else {
                        inFlightPairingSaveWaiters[publicKey, default: [:]][waiterID] = continuation
                        if let observer = revokeWaitObserver {
                            Task { await observer(publicKey) }
                        }
                    }
                }
            } onCancel: {
                Task { await self.cancelInFlightPairingSaveWaiter(waiterID, for: publicKey) }
            }
            if Task.isCancelled, (inFlightPairingSaves[publicKey] ?? 0) > 0 {
                throw .connectionClosed
            }
        }
    }

    private func cancelInFlightPairingSaveWaiter(_ waiterID: UUID, for publicKey: NoisePublicKey) {
        guard var waiters = inFlightPairingSaveWaiters[publicKey],
              let continuation = waiters.removeValue(forKey: waiterID)
        else {
            return
        }
        if waiters.isEmpty {
            inFlightPairingSaveWaiters.removeValue(forKey: publicKey)
        } else {
            inFlightPairingSaveWaiters[publicKey] = waiters
        }
        continuation.resume()
    }

    private func clearDurableRevokeMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        clearingRevokeMarks.insert(publicKey)
        defer { finishRevokeMarkClear(for: publicKey) }
        try await revokeMarkStore.clearMark(for: publicKey)
    }

    private func finishRevokeMarkClear(for publicKey: NoisePublicKey) {
        clearingRevokeMarks.remove(publicKey)
        if let waiters = revokeMarkClearWaiters.removeValue(forKey: publicKey) {
            for continuation in waiters.values {
                continuation.resume()
            }
        }
    }

    private func waitForRevokeMarkClear(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        while clearingRevokeMarks.contains(publicKey) {
            if Task.isCancelled {
                throw .connectionClosed
            }
            let waiterID = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    if !clearingRevokeMarks.contains(publicKey) || Task.isCancelled {
                        continuation.resume()
                    } else {
                        revokeMarkClearWaiters[publicKey, default: [:]][waiterID] = continuation
                    }
                }
            } onCancel: {
                Task { await self.cancelRevokeMarkClearWaiter(waiterID, for: publicKey) }
            }
            if Task.isCancelled, clearingRevokeMarks.contains(publicKey) {
                throw .connectionClosed
            }
        }
    }

    private func cancelRevokeMarkClearWaiter(_ waiterID: UUID, for publicKey: NoisePublicKey) {
        guard var waiters = revokeMarkClearWaiters[publicKey],
              let continuation = waiters.removeValue(forKey: waiterID)
        else {
            return
        }
        if waiters.isEmpty {
            revokeMarkClearWaiters.removeValue(forKey: publicKey)
        } else {
            revokeMarkClearWaiters[publicKey] = waiters
        }
        continuation.resume()
    }

    private func endPeerRevokeCall(for publicKey: NoisePublicKey) {
        let remaining = (activePeerRevokeCalls[publicKey] ?? 1) - 1
        if remaining <= 0 {
            activePeerRevokeCalls.removeValue(forKey: publicKey)
        } else {
            activePeerRevokeCalls[publicKey] = remaining
        }
        decrementActiveRevocation(for: publicKey)
    }

    func disconnectSession(sessionID: UUID, reason: RevokeSessionReason) async {
        guard let active = activeConnection, active.id == sessionID else {
            return
        }
        let wireReason = reason.wireReason(for: active.stateMachine.negotiatedFeatures)
        if let payload = try? ControlMessage.revokeSession(reason: wireReason).encode(),
           let frame = try? WireFrame(channel: .control, payload: payload) {
            try? await sendFrame(frame, forSession: active.id)
        }
        if activeConnection?.id == active.id {
            activeConnection = nil
        }
        stopControlWriter(for: active.id, cause: .connectionClosed)
        await active.mediaSender?.closeMedia()
        await active.channel.closeGracefully()
    }
}
