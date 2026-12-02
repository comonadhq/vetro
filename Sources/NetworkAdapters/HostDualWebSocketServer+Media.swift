import CryptoNoise
import Foundation

extension HostDualWebSocketServer {
    func registerMediaSubsession(
        sessionID: UUID,
        controlTransport: TransportSession
    ) async throws(NetworkAdapterError) -> MediaSubsessionRegistration {
        if let mediaRegistrationHook {
            await mediaRegistrationHook()
        }
        pruneExpiredBinds()
        let subsession: DualWebSocketSubsession
        do {
            subsession = try controlTransport.deriveDualWebSocketMediaSubsession()
        } catch {
            throw .noise(error)
        }
        let mediaChannel = if let mediaWriteInterceptor {
            DualWebSocketMediaChannel(
                sessionID: sessionID,
                mediaTransport: subsession.mediaSession,
                writeInterceptor: mediaWriteInterceptor
            )
        } else {
            DualWebSocketMediaChannel(
                sessionID: sessionID,
                mediaTransport: subsession.mediaSession
            )
        }
        let bindID = subsession.bindID
        activeMediaChannels[sessionID] = mediaChannel
        pendingMediaBinds[bindID] = PendingMediaBind(
            sessionID: sessionID,
            bindingToken: subsession.bindingToken,
            mediaChannel: mediaChannel,
            mediaTransport: subsession.mediaSession,
            expiresAtUnixSeconds: clock() + Self.mediaBindTTLSeconds
        )
        return MediaSubsessionRegistration(mediaSender: mediaChannel) { [weak self] in
            await self?.rollbackMediaRegistration(bindID: bindID, sessionID: sessionID)
        }
    }

    func registerProbeSubsession(controlTransport: TransportSession) throws(NetworkAdapterError) {
        pruneExpiredBinds()
        let subsession: DualWebSocketSubsession
        do {
            subsession = try controlTransport.deriveDualWebSocketMediaSubsession()
        } catch {
            throw .noise(error)
        }
        if pendingProbeBinds.count >= Self.maxPendingProbes, let oldest = pendingProbeBinds.keys.first {
            pendingProbeBinds.removeValue(forKey: oldest)
        }
        pendingProbeBinds[subsession.bindID] = PendingProbeBind(
            bindingToken: subsession.bindingToken,
            mediaTransport: subsession.mediaSession,
            expiresAtUnixSeconds: clock() + Self.probeBindTTLSeconds
        )
    }

    func handleMediaWebSocket(stream: LoopbackWebSocketStream) async {
        pruneExpiredBinds()
        let message: DualWebSocketMediaBindMessage
        do throws(NetworkAdapterError) {
            let raw = try await stream.readBinaryMessage()
            message = try DualWebSocketMediaBindMessage.decode(raw)
        } catch {
            await rejectMediaBind(on: stream)
            return
        }
        switch message.mode {
        case .session:
            await completeSessionMediaBind(message, on: stream)
        case .probe:
            await completeProbeMediaBind(message, on: stream)
        }
    }

    func completeSessionMediaBind(
        _ message: DualWebSocketMediaBindMessage,
        on stream: LoopbackWebSocketStream
    ) async {
        guard var pending = pendingMediaBinds.removeValue(forKey: message.bindID),
              clock() <= pending.expiresAtUnixSeconds,
              await arbiter.activeSessionID == pending.sessionID
        else {
            await rejectMediaBind(on: stream)
            return
        }
        var expected = HandshakeConfirmation.mediaBindTag
        expected.append(pending.bindingToken)
        guard let decrypted = try? pending.mediaTransport.decrypt(
                  message.encryptedProof,
                  associatedData: message.bindID
              ), NoiseEncoding.constantTimeEquals(decrypted, expected),
              let ack = try? pending.mediaTransport.encrypt(
                  HandshakeConfirmation.mediaReadyTag,
                  associatedData: message.bindID
              ),
              let readyBytes = try? HandshakeFinalResponse.ready(encryptedAck: ack).encode()
        else {
            await rejectMediaBind(on: stream)
            return
        }
        do throws(NetworkAdapterError) {
            try await stream.sendBinaryMessage(readyBytes)
        } catch {
            await stream.close()
            return
        }
        await pending.mediaChannel.attach(
            stream: stream,
            boundTransport: pending.mediaTransport,
            arbiter: arbiter
        )
    }

    func completeProbeMediaBind(
        _ message: DualWebSocketMediaBindMessage,
        on stream: LoopbackWebSocketStream
    ) async {
        guard var pending = pendingProbeBinds.removeValue(forKey: message.bindID),
              clock() <= pending.expiresAtUnixSeconds
        else {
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
        try? await stream.sendBinaryMessage(readyBytes)
        await stream.close()
    }

    func rejectMediaBind(on stream: LoopbackWebSocketStream) async {
        if let bytes = try? HandshakeFinalResponse.rejected(.dualWebSocketMediaBindFailed).encode() {
            try? await stream.sendBinaryMessage(bytes)
        }
        await stream.close()
    }

    func rollbackMediaRegistration(bindID: Data, sessionID: UUID) async {
        pendingMediaBinds.removeValue(forKey: bindID)
        if let channel = activeMediaChannels.removeValue(forKey: sessionID) {
            await channel.closeMedia()
        }
    }

    func cleanupSessionMedia(sessionID: UUID) async {
        for (bindID, bind) in pendingMediaBinds where bind.sessionID == sessionID {
            pendingMediaBinds.removeValue(forKey: bindID)
        }
        if let channel = activeMediaChannels.removeValue(forKey: sessionID) {
            await channel.closeMedia()
        }
    }

    func pruneExpiredBinds() {
        let now = clock()
        for (bindID, bind) in pendingMediaBinds where now > bind.expiresAtUnixSeconds {
            pendingMediaBinds.removeValue(forKey: bindID)
        }
        for (bindID, bind) in pendingProbeBinds where now > bind.expiresAtUnixSeconds {
            pendingProbeBinds.removeValue(forKey: bindID)
        }
    }
}
