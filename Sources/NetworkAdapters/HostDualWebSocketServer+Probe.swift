import CryptoNoise
import Foundation

extension HostDualWebSocketServer {
    struct ProbeBindDeadline: Sendable {
        let hasPassed: @Sendable () -> Bool
        let wait: @Sendable () async throws -> Void

        init(after ttl: Duration, on clock: some Clock<Duration>) {
            let deadline = clock.now.advanced(by: ttl)
            hasPassed = { clock.now > deadline }
            wait = { try await clock.sleep(until: deadline, tolerance: nil) }
        }
    }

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
        let deadline = ProbeBindDeadline(after: probeBindTTL, on: probeBindClock)
        let cleanupTask = Task { [weak self] in
            do {
                try await deadline.wait()
            } catch {
                return
            }
            await self?.reclaimProbeBind(bindID: bindID)
        }
        pendingProbeBinds[bindID] = PendingProbeBind(
            bindingToken: subsession.bindingToken,
            mediaTransport: subsession.mediaSession,
            expiresAtUnixSeconds: clock() + Self.probeBindTTLSeconds,
            deadline: deadline,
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
        guard clock() <= pending.expiresAtUnixSeconds, !pending.deadline.hasPassed() else {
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
        await sendLastBytes(readyBytes, on: stream)
    }

    func sendLastBytes(_ bytes: Data?, on stream: LoopbackWebSocketStream) async {
        if let bytes {
            let lifetime = CompositeSocketLifetime()
            lifetime.register(
                abort: { Task { await stream.close() } },
                waitForClosure: { await stream.close() }
            )
            try? await withSocketDeadline(
                deadlineFromNow(seconds: handshakeTimeoutSeconds),
                lifetime: lifetime
            ) {
                try await stream.sendBinaryMessage(bytes)
            }
        }
        await stream.close()
    }
}
