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
}
