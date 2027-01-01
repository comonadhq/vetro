import dnssd
import Foundation
import Network

public enum LocalNetworkNews: Equatable, Sendable {
    case registered
    case denied
}

func localNetworkNews(from state: NWListener.State) -> LocalNetworkNews? {
    switch state {
    case let .waiting(error), let .failed(error):
        error == .dns(DNSServiceErrorType(kDNSServiceErr_PolicyDenied)) ? .denied : nil
    case .setup, .ready, .cancelled:
        nil
    @unknown default:
        nil
    }
}

func listenerStateHandler(
    after handlerOfTheStart: (@Sendable (NWListener.State) -> Void)?,
    tell: @escaping @Sendable (LocalNetworkNews) -> Void
) -> @Sendable (NWListener.State) -> Void {
    { state in
        handlerOfTheStart?(state)
        if let news = localNetworkNews(from: state) {
            tell(news)
        }
    }
}

extension HostQuicServer {
    struct PendingStartConnection {
        let id: UUID
        let connection: NWConnection
    }

    var activeUnauthenticatedConnectionCount: Int {
        unauthenticatedConnectionIDs.count
    }

    func setMaxUnauthenticatedConnectionsForTesting(_ limit: Int) {
        maxUnauthenticatedConnections = max(1, limit)
    }

    func setExcessConnectionRejectedHookForTesting(_ hook: (@Sendable (NWConnection) -> Void)?) {
        excessConnectionRejectedHook = hook
    }

    func prepareIncomingChannel(
        _ connection: NWConnection,
        connectionID: UUID,
        acceptedEpoch: UInt64
    ) async -> QuicStreamChannel? {
        guard !isStopped, acceptedEpoch == serverEpoch else {
            abortUnstartedConnection(connection)
            return nil
        }
        connectingConnections[connectionID] = connection
        startedIncomingConnectionCount += 1
        let targetQueue = queue
        let lifetime = CompositeSocketLifetime()
        lifetime.register(abort: { connection.cancel() })
        do {
            try await withSocketDeadline(
                deadlineFromNow(seconds: configuration.handshakeTimeoutSeconds),
                lifetime: lifetime
            ) {
                try await waitUntilConnectionReady(connection, queue: targetQueue)
            }
        } catch {
            connectingConnections.removeValue(forKey: connectionID)
            connection.cancel()
            return nil
        }
        connectingConnections.removeValue(forKey: connectionID)
        guard !isStopped, acceptedEpoch == serverEpoch else {
            connection.cancel()
            return nil
        }
        return QuicStreamChannel(connection: connection)
    }

    func discardStartingListener(for listenEpoch: UInt64) {
        if let listener = startingListeners.removeValue(forKey: listenEpoch) {
            releases.cancel(listener)
        }
        let queuedConnections = pendingStartConnections.removeValue(forKey: listenEpoch) ?? []
        for entry in queuedConnections {
            unauthenticatedConnectionIDs.remove(entry.id)
            abortUnstartedConnection(entry.connection)
        }
    }

    func abortUnstartedConnection(_ connection: NWConnection) {
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                connection.stateUpdateHandler = nil
                connection.forceCancel()
            case .failed, .cancelled:
                connection.stateUpdateHandler = nil
            case .setup, .waiting, .preparing:
                break
            @unknown default:
                break
            }
        }
        startedIncomingConnectionCount += 1
        connection.start(queue: queue)
    }

    public func setLocalNetworkHandler(_ handler: (@Sendable (LocalNetworkNews) -> Void)?) {
        localNetworkHandler = handler
    }

    public func renewAdvertisement() {
        guard let listener, let listeningPort else {
            return
        }
        listener.service = nil
        configureBonjourService(on: listener, port: listeningPort)
    }

    func configureBonjourService(on nwListener: NWListener, port: UInt16) {
        guard configuration.enableBonjour else {
            return
        }
        followLocalNetwork(on: nwListener)
        let advertisement = BonjourHostAdvertisement(
            hostName: configuration.hostName,
            hostPublicKey: hostStaticKey.publicKey,
            port: port
        )
        nwListener.service = NWListener.Service(
            name: advertisement.hostName,
            type: BonjourHostAdvertisement.serviceType,
            txtRecord: advertisement.makeTXTRecord()
        )
    }

    private func followLocalNetwork(on nwListener: NWListener) {
        guard nwListener.serviceRegistrationUpdateHandler == nil, let handler = localNetworkHandler else {
            return
        }
        nwListener.serviceRegistrationUpdateHandler = { change in
            if case .add = change {
                handler(.registered)
            }
        }
        nwListener.stateUpdateHandler = listenerStateHandler(after: nwListener.stateUpdateHandler, tell: handler)
    }
}
