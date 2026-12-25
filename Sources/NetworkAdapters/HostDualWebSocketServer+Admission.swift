import Foundation

extension HostDualWebSocketServer {
    var activeUnauthenticatedConnectionCount: Int {
        unauthenticatedConnectionIDs.count
    }

    func setMaxUnauthenticatedConnectionsForTesting(_ limit: Int) {
        maxUnauthenticatedConnections = max(1, limit)
    }

    func releaseUnauthenticatedConnection(_ connectionID: UUID) {
        unauthenticatedConnectionIDs.remove(connectionID)
    }

    func makeMediaRegistrationHooks(for connectionID: UUID) -> MediaRegistrationHooks {
        MediaRegistrationHooks(
            sessionRegistrar: { [weak self] sessionID, subsession throws(NetworkAdapterError) in
                guard let self else {
                    throw .connectionClosed
                }
                await self.releaseUnauthenticatedConnection(connectionID)
                return await self.registerMediaSubsession(sessionID: sessionID, subsession: subsession)
            },
            probeRegistrar: { [weak self] subsession throws(NetworkAdapterError) in
                guard let self else {
                    throw .connectionClosed
                }
                await self.releaseUnauthenticatedConnection(connectionID)
                await self.registerProbeSubsession(subsession: subsession)
            }
        )
    }

    func completeWebSocketUpgrade(
        request: WebSocketHTTPRequest,
        on stream: LoopbackWebSocketStream,
        connectionID: UUID,
        acceptedListenEpoch: UInt64
    ) async {
        guard request.path == Self.controlPath || request.path == Self.mediaPath else {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.sendFinalRawBytesAndClose(
                WebSocketHTTPCodec.errorResponse(statusCode: 404, reason: "Not Found")
            )
            return
        }
        do throws(NetworkAdapterError) {
            try WebSocketHTTPCodec.validateUpgradeHeaders(request.headers)
        } catch {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.sendFinalRawBytesAndClose(
                WebSocketHTTPCodec.errorResponse(statusCode: 400, reason: "Bad Request")
            )
            return
        }
        let authEpoch = serverEpoch
        let routeContext: PeerRouteContext
        do throws(NetworkAdapterError) {
            routeContext = try await authorizeUpgrade(headers: request.headers, acceptedEpoch: authEpoch)
        } catch {
            inFlightStreams.removeValue(forKey: connectionID)
            await sendUpgradeRejectionAndClose(error, on: stream)
            return
        }
        guard !isStopped, acceptedListenEpoch == listenEpoch, authEpoch == serverEpoch else {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }
        guard let wsKey = request.webSocketKey else {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.sendFinalRawBytesAndClose(
                WebSocketHTTPCodec.errorResponse(statusCode: 400, reason: "Bad Request")
            )
            return
        }
        do throws(NetworkAdapterError) {
            let acceptBytes = WebSocketHTTPCodec.acceptResponse(forKey: wsKey)
            try await runWithTimeout(seconds: handshakeTimeoutSeconds) {
                try await stream.sendRawBytes(acceptBytes)
            }
        } catch {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }
        guard !isStopped, acceptedListenEpoch == listenEpoch, authEpoch == serverEpoch else {
            inFlightStreams.removeValue(forKey: connectionID)
            await stream.close()
            return
        }

        if request.path == Self.controlPath {
            await handleControlWebSocket(stream: stream, connectionID: connectionID, routeContext: routeContext)
        } else {
            await handleMediaWebSocket(stream: stream, connectionID: connectionID)
        }
    }

    func handleAuthCallbackRequest(
        _ request: WebSocketHTTPRequest,
        on stream: LoopbackWebSocketStream,
        connectionID: UUID
    ) async {
        defer { inFlightStreams.removeValue(forKey: connectionID) }
        guard case let .namedTunnel(accessValidator) = routeMode, let validator = accessValidator else {
            await stream.sendFinalRawBytesAndClose(
                WebSocketHTTPCodec.errorResponse(statusCode: 404, reason: "Not Found")
            )
            return
        }
        guard request.headers["sec-fetch-dest", default: "document"] == "document" else {
            await stream.sendFinalRawBytesAndClose(
                WebSocketHTTPCodec.errorResponse(statusCode: 403, reason: "Forbidden")
            )
            return
        }
        guard let rawJWT = CloudflareAccessJWKSValidator.extractJWT(fromHeaders: request.headers) else {
            let err = NetworkAdapterError.cloudflareAccessUnauthorized("missing Cf-Access-Jwt-Assertion header")
            await sendUpgradeRejectionAndClose(err, on: stream)
            return
        }
        let authEpoch = serverEpoch
        do throws(NetworkAdapterError) {
            _ = try await validator.validate(jwt: rawJWT)
        } catch {
            await sendUpgradeRejectionAndClose(error, on: stream)
            return
        }
        guard authEpoch == serverEpoch else {
            await stream.close()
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
}
