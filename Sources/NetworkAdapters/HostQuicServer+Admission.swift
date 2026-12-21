import Foundation
import Network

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

    func discardStartingListener(for listenEpoch: UInt64, listener nwListener: NWListener) {
        startingListeners.removeValue(forKey: listenEpoch)
        let queuedConnections = pendingStartConnections.removeValue(forKey: listenEpoch) ?? []
        for entry in queuedConnections {
            unauthenticatedConnectionIDs.remove(entry.id)
            abortUnstartedConnection(entry.connection)
        }
        nwListener.cancel()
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
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + .milliseconds(500)) { [weak connection] in
            connection?.stateUpdateHandler = nil
            connection?.forceCancel()
        }
    }

    func configureBonjourService(on nwListener: NWListener, port: UInt16) {
        guard configuration.enableBonjour else {
            return
        }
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
}
