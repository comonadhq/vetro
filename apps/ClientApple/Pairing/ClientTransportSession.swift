import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters

struct TransportPairingParameters: Sendable {
    let host: String
    let port: UInt16
    let hostPublicKey: NoisePublicKey
    let preSharedKey: NoisePreSharedKey
    let clientName: String
}

protocol ClientTransportSession: Sendable {
    func pair(
        parameters: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String

    func pair(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey,
        clientName: String,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String

    func connect(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError)
    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame
    func close() async
}

extension ClientTransportSession {
    func pair(
        dualWSSEndpoint _: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey,
        preSharedKey _: NoisePreSharedKey,
        clientName _: String,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionFailed("Dual-WSS transport is unavailable on this session.")
    }

    func connect(
        dualWSSEndpoint _: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionFailed("Dual-WSS transport is unavailable on this session.")
    }
}

extension ClientQuicTransport: ClientTransportSession {
    func pair(
        parameters: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        try await pair(
            host: parameters.host,
            port: parameters.port,
            hostPublicKey: parameters.hostPublicKey,
            preSharedKey: parameters.preSharedKey,
            clientName: parameters.clientName,
            onProvisionalSAS: onProvisionalSAS
        )
    }
}

actor LiveClientTransportSession: ClientTransportSession {
    private enum ActiveBackend {
        case quic(ClientQuicTransport)
        case dualWSS(ClientDualWebSocketTransport)
    }

    private let clientStaticKey: NoisePrivateKey
    private var backend: ActiveBackend?

    init(clientStaticKey: NoisePrivateKey) {
        self.clientStaticKey = clientStaticKey
    }

    func pair(
        parameters: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        await close()
        let quic = ClientQuicTransport(clientStaticKey: clientStaticKey)
        backend = .quic(quic)
        return try await quic.pair(parameters: parameters, onProvisionalSAS: onProvisionalSAS)
    }

    func pair(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey,
        clientName: String,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        await close()
        let wss = ClientDualWebSocketTransport(clientStaticKey: clientStaticKey)
        backend = .dualWSS(wss)
        let ticketID = PairingTicket.deriveTicketID(from: preSharedKey)
        let result = try await wss.pair(
            endpoint: dualWSSEndpoint,
            hostPublicKey: hostPublicKey,
            ticketID: ticketID,
            preSharedKey: preSharedKey,
            clientName: clientName,
            onProvisionalSAS: onProvisionalSAS
        )
        return result.shortAuthenticationString
    }

    func connect(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        await close()
        let quic = ClientQuicTransport(clientStaticKey: clientStaticKey)
        backend = .quic(quic)
        return try await quic.connect(endpoint: endpoint, hostPublicKey: hostPublicKey)
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        await close()
        let quic = ClientQuicTransport(clientStaticKey: clientStaticKey)
        backend = .quic(quic)
        return try await quic.connect(host: host, port: port, hostPublicKey: hostPublicKey)
    }

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        await close()
        let wss = ClientDualWebSocketTransport(clientStaticKey: clientStaticKey)
        backend = .dualWSS(wss)
        let result = try await wss.connect(endpoint: dualWSSEndpoint, hostPublicKey: hostPublicKey)
        return result.shortAuthenticationString
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        switch backend {
        case let .quic(quic):
            try await quic.sendFrame(frame)
        case let .dualWSS(wss):
            try await wss.sendFrame(frame)
        case nil:
            throw .connectionClosed
        }
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        switch backend {
        case let .quic(quic):
            try await quic.receiveFrame()
        case let .dualWSS(wss):
            try await wss.receiveFrame()
        case nil:
            throw .connectionClosed
        }
    }

    func close() async {
        let previous = backend
        backend = nil
        switch previous {
        case let .quic(quic):
            await quic.close()
        case let .dualWSS(wss):
            await wss.close()
        case nil:
            break
        }
    }
}
