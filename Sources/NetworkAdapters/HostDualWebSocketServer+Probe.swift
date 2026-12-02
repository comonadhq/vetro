import CryptoNoise
import Foundation

extension HostDualWebSocketServer {
    var pendingProbeBindCount: Int {
        pendingProbeBinds.count
    }

    func registerProbeSubsession(subsession: DualWebSocketSubsession) {
        pruneExpiredBinds()
        if pendingProbeBinds.count >= Self.maxPendingProbes,
           let oldest = pendingProbeBinds.keys.first,
           let evicted = pendingProbeBinds.removeValue(forKey: oldest) {
            evicted.cleanupTask.cancel()
        }
        let bindID = subsession.bindID
        let ttl = probeBindTTL
        let cleanupTask = Task { [weak self] in
            do {
                try await Task.sleep(for: ttl)
            } catch {
                return
            }
            await self?.reclaimProbeBind(bindID: bindID)
        }
        pendingProbeBinds[bindID] = PendingProbeBind(
            bindingToken: subsession.bindingToken,
            mediaTransport: subsession.mediaSession,
            expiresAtUnixSeconds: clock() + Self.probeBindTTLSeconds,
            expiresAtMonotonic: ContinuousClock.now + ttl,
            cleanupTask: cleanupTask
        )
    }

    func reclaimProbeBind(bindID: Data) {
        guard let removed = pendingProbeBinds.removeValue(forKey: bindID) else {
            return
        }
        removed.cleanupTask.cancel()
    }

    func completeProbeMediaBind(
        _ message: DualWebSocketMediaBindMessage,
        on stream: LoopbackWebSocketStream
    ) async {
        guard var pending = pendingProbeBinds.removeValue(forKey: message.bindID) else {
            await rejectMediaBind(on: stream)
            return
        }
        pending.cleanupTask.cancel()
        guard clock() <= pending.expiresAtUnixSeconds, ContinuousClock.now <= pending.expiresAtMonotonic else {
            await rejectMediaBind(on: stream)
            return
        }
        var expected = HandshakeConfirmation.mediaProbeTag
        expected.append(pending.bindingToken)
        guard let decrypted = try? pending.mediaTransport.decrypt(
                  message.encryptedProof,
                  associatedData: message.bindID
              ), NoiseEncoding.constantTimeEquals(decrypted, expected),
              let ack = try? pending.mediaTransport.encrypt(
                  HandshakeConfirmation.mediaProbeReadyTag,
                  associatedData: message.bindID
              ),
              let readyBytes = try? HandshakeFinalResponse.ready(encryptedAck: ack).encode()
        else {
            await rejectMediaBind(on: stream)
            return
        }
        let lifetime = CompositeSocketLifetime()
        lifetime.register(
            abort: { Task { await stream.close() } },
            waitForClosure: { await stream.close() }
        )
        _ = try? await withSocketDeadline(
            deadlineFromNow(seconds: handshakeTimeoutSeconds),
            lifetime: lifetime
        ) {
            try await stream.sendBinaryMessage(readyBytes)
        }
        await stream.close()
    }
}
