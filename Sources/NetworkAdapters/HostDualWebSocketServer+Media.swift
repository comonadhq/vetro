import CryptoNoise
import Foundation
import TransportCore

extension HostDualWebSocketServer {
    func authorizeUpgrade(
        headers: [String: String],
        acceptedEpoch: UInt64
    ) async throws(NetworkAdapterError) -> PeerRouteContext {
        switch routeMode {
        case let .namedTunnel(accessValidator):
            if let accessValidator {
                _ = try await accessValidator.validate(headers: headers)
            }
            return PeerRouteContext(
                listenerID: listenerID,
                acceptedEpoch: acceptedEpoch,
                transportKind: .cloudflareNamedTunnel,
                remoteAddress: nil,
                tailscalePeerIdentity: nil,
                tailscaleLocalAPIGeneration: nil,
                requiresQuickTunnelApproval: false
            )
        case let .quickTunnel(policyGuard, startedAt):
            try await validateQuickTunnelUpgrade(policyGuard: policyGuard, startedAt: startedAt)
            return PeerRouteContext(
                listenerID: listenerID,
                acceptedEpoch: acceptedEpoch,
                transportKind: .cloudflareQuickTunnel,
                remoteAddress: nil,
                tailscalePeerIdentity: nil,
                tailscaleLocalAPIGeneration: nil,
                requiresQuickTunnelApproval: policyGuard.requiresHostApproval
            )
        }
    }

    private func validateQuickTunnelUpgrade(
        policyGuard: QuickTunnelGuard,
        startedAt: Int64
    ) async throws(NetworkAdapterError) {
        guard policyGuard.isEnabled else {
            throw .quickTunnelDisabled
        }
        let hasActiveSession = await arbiter.activeSessionID != nil
        let activeKind = await arbiter.activeTransportKind
        let isActiveQuickSession = hasActiveSession && activeKind == .cloudflareQuickTunnel
        if let quickTunnelExpiryProvider {
            guard let authoritativeExpiresAt = await quickTunnelExpiryProvider() else {
                throw .quickTunnelExpired
            }
            let now = clock()
            guard isActiveQuickSession || now < authoritativeExpiresAt else {
                throw .quickTunnelExpired
            }
            return
        }
        let now = clock()
        if isActiveQuickSession {
            quickTunnelLastActivityUnixSeconds = max(quickTunnelLastActivityUnixSeconds ?? startedAt, now)
        }
        let lastActivity = quickTunnelLastActivityUnixSeconds ?? startedAt
        do throws(AccessPolicyError) {
            try policyGuard.validateActive(startedAtUnixSeconds: lastActivity, nowUnixSeconds: now)
        } catch .quickTunnelDisabled {
            throw .quickTunnelDisabled
        } catch {
            throw .quickTunnelExpired
        }
    }

    func registerMediaSubsession(
        sessionID: UUID,
        subsession: DualWebSocketSubsession
    ) async -> MediaSubsessionRegistration {
        if let mediaRegistrationHook {
            await mediaRegistrationHook()
        }
        pruneExpiredBinds()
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
            expiresAtUnixSeconds: clock() + Self.mediaBindTTLSeconds,
            bindWaiter: nil
        )
        return MediaSubsessionRegistration(
            mediaSender: mediaChannel,
            awaitBind: { [weak self] () async throws(NetworkAdapterError) in
                guard let self else {
                    throw .connectionClosed
                }
                try await self.awaitMediaBind(bindID: bindID, sessionID: sessionID)
            },
            finishAttach: { [weak self] () async throws(NetworkAdapterError) in
                guard let self else {
                    throw .connectionClosed
                }
                try await self.sendMediaReadyAck(sessionID: sessionID)
            },
            activateMedia: { [weak self] in
                await self?.activateBoundMedia(sessionID: sessionID)
            },
            rejectBoundMedia: { [weak self] code in
                await self?.rejectBoundMedia(sessionID: sessionID, code: code)
            },
            rollback: { [weak self] in
                await self?.rollbackMediaRegistration(bindID: bindID, sessionID: sessionID)
            }
        )
    }

    func sendUpgradeRejectionAndClose(_ error: NetworkAdapterError, on stream: LoopbackWebSocketStream) async {
        let response: Data = switch error {
        case let .cloudflareAccessUnauthorized(reason):
            WebSocketHTTPCodec.errorResponse(statusCode: 401, reason: "Unauthorized", body: reason)
        case let .cloudflareAccessForbidden(reason):
            WebSocketHTTPCodec.errorResponse(statusCode: 403, reason: "Forbidden", body: reason)
        case let .cloudflareJWKSUnavailable(reason):
            WebSocketHTTPCodec.errorResponse(statusCode: 503, reason: "Service Unavailable", body: reason)
        case .quickTunnelDisabled, .quickTunnelExpired:
            WebSocketHTTPCodec.errorResponse(
                statusCode: 503,
                reason: "Service Unavailable",
                body: "Quick Tunnel unavailable"
            )
        default:
            WebSocketHTTPCodec.errorResponse(statusCode: 403, reason: "Forbidden")
        }
        await stream.sendFinalRawBytesAndClose(response)
    }

    func handleAuthCallbackRequest(
        _ request: WebSocketHTTPRequest,
        on stream: LoopbackWebSocketStream,
        connectionID: UUID
    ) async {
        inFlightStreams.removeValue(forKey: connectionID)
        guard case let .namedTunnel(accessValidator) = routeMode, let validator = accessValidator else {
            await stream.sendFinalRawBytesAndClose(
                WebSocketHTTPCodec.errorResponse(statusCode: 404, reason: "Not Found")
            )
            return
        }
        guard let rawJWT = CloudflareAccessJWKSValidator.extractJWT(fromHeaders: request.headers) else {
            let err = NetworkAdapterError.cloudflareAccessUnauthorized("missing Cf-Access-Jwt-Assertion header")
            await sendUpgradeRejectionAndClose(err, on: stream)
            return
        }
        do throws(NetworkAdapterError) {
            _ = try await validator.validate(jwt: rawJWT)
        } catch {
            await sendUpgradeRejectionAndClose(error, on: stream)
            return
        }
        guard let components = URLComponents(string: "https://vetro.invalid\(request.rawTarget)"),
              let items = components.queryItems,
              let redirect = items.first(where: { $0.name == "redirect" })?.value,
              redirect == Self.allowedAuthCallbackRedirect,
              let nonce = items.first(where: { $0.name == "nonce" })?.value,
              Self.isValidCallbackNonce(nonce),
              let encodedJWT = rawJWT.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else {
            await stream.sendFinalRawBytesAndClose(
                WebSocketHTTPCodec.errorResponse(statusCode: 400, reason: "Bad Request")
            )
            return
        }
        let location = "\(Self.allowedAuthCallbackRedirect)#cf_authorization=\(encodedJWT)&nonce=\(nonce)"
        await stream.sendFinalRawBytesAndClose(WebSocketHTTPCodec.redirectResponse(location: location))
    }

    static func isValidCallbackNonce(_ nonce: String) -> Bool {
        guard nonce.count >= 16, nonce.count <= 128 else {
            return false
        }
        return nonce.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 0x30 && scalar.value <= 0x39)
                || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A)
                || scalar == "-" || scalar == "_"
        }
    }

    func handleMediaWebSocket(stream: LoopbackWebSocketStream, connectionID: UUID) async {
        pruneExpiredBinds()
        let message: DualWebSocketMediaBindMessage
        do throws(NetworkAdapterError) {
            let raw = try await runWithTimeout(seconds: handshakeTimeoutSeconds) {
                try await stream.readBinaryMessage(maxBytes: DualWebSocketMediaBindMessage.maxEncodedBytes)
            }
            message = try DualWebSocketMediaBindMessage.decode(raw)
        } catch {
            inFlightStreams.removeValue(forKey: connectionID)
            if error == .requestTimedOut || error == .connectionClosed {
                await stream.close()
            } else {
                await rejectMediaBind(on: stream)
            }
            return
        }
        switch message.mode {
        case .session:
            await completeSessionMediaBind(message, on: stream, connectionID: connectionID)
        case .probe:
            inFlightStreams.removeValue(forKey: connectionID)
            await completeProbeMediaBind(message, on: stream)
        }
    }

    func awaitMediaBind(bindID: Data, sessionID: UUID) async throws(NetworkAdapterError) {
        if boundMediaAttachments[sessionID] != nil {
            return
        }
        guard pendingMediaBinds[bindID] != nil else {
            throw .dualWebSocketMediaBindFailed("media bind state missing")
        }
        let timeout = mediaBindTimeoutSeconds
        let result: Result<Void, NetworkAdapterError>
        do throws(NetworkAdapterError) {
            result = try await runWithTimeout(seconds: timeout) {
                await self.waitForMediaBindSignal(bindID: bindID, sessionID: sessionID)
            }
        } catch {
            await cancelPendingMediaBind(bindID: bindID, sessionID: sessionID, error: error)
            throw error
        }
        switch result {
        case .success:
            return
        case let .failure(error):
            await cancelPendingMediaBind(bindID: bindID, sessionID: sessionID, error: error)
            throw error
        }
    }

    func sendMediaReadyAck(sessionID: UUID) async throws(NetworkAdapterError) {
        guard var attachment = boundMediaAttachments[sessionID],
              activeMediaChannels[sessionID] != nil
        else {
            throw .dualWebSocketMediaBindFailed("bound media attachment missing")
        }
        let readyBytes: Data
        do {
            let ack = try attachment.boundTransport.encrypt(
                HandshakeConfirmation.mediaReadyTag,
                associatedData: attachment.bindID
            )
            readyBytes = try HandshakeFinalResponse.ready(encryptedAck: ack).encode()
        } catch {
            throw .dualWebSocketMediaBindFailed("failed to encode media ready ack")
        }
        boundMediaAttachments[sessionID] = attachment
        let hook = mediaReadySendHook
        let stream = attachment.stream
        do throws(NetworkAdapterError) {
            try await runWithTimeout(seconds: handshakeTimeoutSeconds) {
                if let hook {
                    try await hook()
                }
                try await stream.sendBinaryMessage(readyBytes)
            }
            guard boundMediaAttachments[sessionID] != nil, activeMediaChannels[sessionID] != nil else {
                throw .connectionClosed
            }
        } catch {
            if let failed = boundMediaAttachments.removeValue(forKey: sessionID) {
                await failed.stream.close()
            } else {
                await stream.close()
            }
            throw error
        }
    }

    func rejectBoundMedia(sessionID: UUID, code: HandshakeRejectionCode) async {
        guard var attachment = boundMediaAttachments.removeValue(forKey: sessionID) else {
            return
        }
        if let bytes = try? encodeServerAuthenticatedRejection(code, transport: &attachment.boundTransport) {
            try? await attachment.stream.sendBinaryMessage(bytes)
        }
        await attachment.stream.close()
    }

    func activateBoundMedia(sessionID: UUID) async {
        guard let attachment = boundMediaAttachments.removeValue(forKey: sessionID),
              let mediaChannel = activeMediaChannels[sessionID]
        else {
            return
        }
        await mediaChannel.attach(
            stream: attachment.stream,
            boundTransport: attachment.boundTransport,
            arbiter: arbiter
        )
    }

    func completeSessionMediaBind(
        _ message: DualWebSocketMediaBindMessage,
        on stream: LoopbackWebSocketStream,
        connectionID: UUID
    ) async {
        guard var pending = pendingMediaBinds.removeValue(forKey: message.bindID),
              clock() <= pending.expiresAtUnixSeconds
        else {
            inFlightStreams.removeValue(forKey: connectionID)
            await rejectMediaBind(on: stream)
            return
        }
        var expected = HandshakeConfirmation.mediaBindTag
        expected.append(pending.bindingToken)
        guard let decrypted = try? pending.mediaTransport.decrypt(
            message.encryptedProof,
            associatedData: message.bindID
        ), NoiseEncoding.constantTimeEquals(decrypted, expected)
        else {
            inFlightStreams.removeValue(forKey: connectionID)
            pending.bindWaiter?.resume(returning: .failure(.dualWebSocketMediaBindFailed("invalid media bind proof")))
            await rejectMediaBind(on: stream)
            return
        }
        boundMediaAttachments[pending.sessionID] = BoundMediaAttachment(
            bindID: message.bindID,
            stream: stream,
            boundTransport: pending.mediaTransport
        )
        inFlightStreams.removeValue(forKey: connectionID)
        pending.bindWaiter?.resume(returning: .success(()))
    }

    func rejectMediaBind(on stream: LoopbackWebSocketStream) async {
        if let bytes = try? HandshakeFinalResponse.rejected(.dualWebSocketMediaBindFailed).encode() {
            try? await stream.sendBinaryMessage(bytes)
        }
        await stream.close()
    }

    func rollbackMediaRegistration(bindID: Data, sessionID: UUID) async {
        if let pending = pendingMediaBinds.removeValue(forKey: bindID) {
            pending.bindWaiter?.resume(returning: .failure(.connectionClosed))
        }
        if let attachment = boundMediaAttachments.removeValue(forKey: sessionID) {
            await attachment.stream.close()
        }
        if let channel = activeMediaChannels.removeValue(forKey: sessionID) {
            await channel.closeMedia()
        }
    }

    func cleanupSessionMedia(sessionID: UUID) async {
        for (bindID, bind) in pendingMediaBinds where bind.sessionID == sessionID {
            pendingMediaBinds.removeValue(forKey: bindID)
            bind.bindWaiter?.resume(returning: .failure(.connectionClosed))
        }
        if let attachment = boundMediaAttachments.removeValue(forKey: sessionID) {
            await attachment.stream.close()
        }
        if let channel = activeMediaChannels.removeValue(forKey: sessionID) {
            await channel.closeMedia()
        }
    }

    func pruneExpiredBinds() {
        let now = clock()
        for (bindID, bind) in pendingMediaBinds where now > bind.expiresAtUnixSeconds {
            pendingMediaBinds.removeValue(forKey: bindID)
            bind.bindWaiter?.resume(returning: .failure(.dualWebSocketMediaBindFailed("media bind expired")))
        }
        for (bindID, bind) in pendingProbeBinds where now > bind.expiresAtUnixSeconds || bind.deadline.hasPassed() {
            pendingProbeBinds.removeValue(forKey: bindID)
            bind.cleanupTask.cancel()
        }
    }

    private func waitForMediaBindSignal(
        bindID: Data,
        sessionID: UUID
    ) async -> Result<Void, NetworkAdapterError> {
        if boundMediaAttachments[sessionID] != nil {
            return .success(())
        }
        guard pendingMediaBinds[bindID] != nil else {
            return .failure(.dualWebSocketMediaBindFailed("media bind cancelled"))
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if boundMediaAttachments[sessionID] != nil {
                    continuation.resume(returning: .success(()))
                    return
                }
                guard var pending = pendingMediaBinds[bindID] else {
                    continuation.resume(returning: .failure(.dualWebSocketMediaBindFailed("media bind cancelled")))
                    return
                }
                pending.bindWaiter = continuation
                pendingMediaBinds[bindID] = pending
            }
        } onCancel: {
            Task {
                await self.cancelPendingMediaBind(bindID: bindID, sessionID: sessionID, error: .connectionClosed)
            }
        }
    }

    private func cancelPendingMediaBind(bindID: Data, sessionID: UUID, error: NetworkAdapterError) async {
        if let pending = pendingMediaBinds.removeValue(forKey: bindID) {
            pending.bindWaiter?.resume(returning: .failure(error))
        }
        if let attachment = boundMediaAttachments.removeValue(forKey: sessionID) {
            await attachment.stream.close()
        }
    }

    func shouldInvalidateForRouteModeTransition(
        from previous: HostDualWebSocketRouteMode,
        to next: HostDualWebSocketRouteMode
    ) -> Bool {
        switch (previous, next) {
        case (.quickTunnel, .namedTunnel), (.namedTunnel, .quickTunnel):
            true
        case let (.namedTunnel, .namedTunnel(accessValidator)):
            accessValidator != nil
        case let (.quickTunnel, .quickTunnel(policyGuard, startedAt)):
            (try? policyGuard.validateActive(
                startedAtUnixSeconds: startedAt,
                nowUnixSeconds: clock()
            )) == nil
        }
    }

    func invalidateForPolicyChange() async {
        nextServerEpoch &+= 1
        let policyEpoch = nextServerEpoch
        serverEpoch = policyEpoch
        let staleStreams = Array(inFlightStreams.values)
        inFlightStreams.removeAll()
        let staleBinds = Array(pendingMediaBinds.values)
        pendingMediaBinds.removeAll()
        let staleAttachments = Array(boundMediaAttachments.values.map(\.stream))
        boundMediaAttachments.removeAll()
        let staleMediaChannels = Array(activeMediaChannels.values)
        activeMediaChannels.removeAll()
        for bind in staleBinds {
            bind.bindWaiter?.resume(returning: .failure(.connectionClosed))
        }
        if let policyInvalidationHook {
            await policyInvalidationHook()
        }
        if hasActiveListener {
            await arbiter.advanceListenerEpoch(policyEpoch, for: listenerID)
        }
        for stream in staleStreams {
            await stream.close()
        }
        for stream in staleAttachments {
            await stream.close()
        }
        for mediaChannel in staleMediaChannels {
            await mediaChannel.closeMedia()
        }
    }

    func setMediaWriteInterceptor(_ interceptor: DualWebSocketMediaChannel.FrameWriteInterceptor?) {
        mediaWriteInterceptor = interceptor
    }

    func setMediaRegistrationHook(_ hook: (@Sendable () async -> Void)?) {
        mediaRegistrationHook = hook
    }

    func setMediaReadySendHook(_ hook: (@Sendable () async throws(NetworkAdapterError) -> Void)?) {
        mediaReadySendHook = hook
    }

    func setStreamTrackedHook(_ hook: (@Sendable (UUID) -> Void)?) {
        streamTrackedHook = hook
    }

    func setPolicyInvalidationHook(_ hook: (@Sendable () async -> Void)?) {
        policyInvalidationHook = hook
    }
}
