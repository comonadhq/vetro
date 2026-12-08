import CoreProtocol
import CryptoNoise
import Foundation

extension HostSessionArbiter {
    public func applyPendingRevokeMarks() async throws(NetworkAdapterError) {
        let markedKeys = try await revokeMarkStore.loadMarks()
        for publicKey in markedKeys {
            guard (activePeerRevokeCalls[publicKey] ?? 0) == 0 else {
                continue
            }
            try await revokePeerWithDurableMark(
                publicKey: publicKey,
                reason: .peerRevoked,
                persistMarkFirst: false
            )
        }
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

    func revokePeerWithDurableMark(
        publicKey: NoisePublicKey,
        reason: RevokeSessionReason,
        persistMarkFirst: Bool = true
    ) async throws(NetworkAdapterError) {
        activePeerRevokeCalls[publicKey, default: 0] += 1
        activeRevocations[publicKey, default: 0] += 1
        defer { endPeerRevokeCall(for: publicKey) }
        committedPairingRevocationGenerations.removeValue(forKey: publicKey)
        activeSavedPairingAttempts.removeValue(forKey: publicKey)
        revocationGenerations[publicKey, default: 0] &+= 1
        try await waitForRevokeMarkClear(for: publicKey)
        if persistMarkFirst {
            try await revokeMarkStore.saveMark(for: publicKey)
        }
        for pending in invalidatePendingHandshakes(for: publicKey) {
            await closeInvalidatedPendingHandshake(pending, reason: reason)
        }
        try await waitForInFlightPairingSaves(for: publicKey)
        try await peerStore.revokePeer(publicKey: publicKey)
        committedPairingRevocationGenerations.removeValue(forKey: publicKey)
        activeSavedPairingAttempts.removeValue(forKey: publicKey)
        revocationGenerations[publicKey, default: 0] &+= 1
        for pending in invalidatePendingHandshakes(for: publicKey) {
            await closeInvalidatedPendingHandshake(pending, reason: reason)
        }
        await disconnectDisplacedSessions(for: publicKey)
        await disconnectActiveSession(for: publicKey, reason: reason)
        if activePeerRevokeCalls[publicKey] == 1 {
            try await clearDurableRevokeMark(for: publicKey)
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
        if let payload = try? ControlMessage.revokeSession(reason: reason).encode(),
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

    private func disconnectActiveSession(for publicKey: NoisePublicKey, reason: RevokeSessionReason) async {
        guard let active = activeConnection, active.peerPublicKey == publicKey else {
            return
        }
        await disconnectSession(sessionID: active.id, reason: reason)
    }
}
