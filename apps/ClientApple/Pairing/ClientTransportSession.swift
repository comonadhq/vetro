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
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError)
    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame
    func flushInboundAudio() async
    func close() async
}

extension ClientTransportSession {
    func flushInboundAudio() async {}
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
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds _: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        try await connect(host: host, port: port, hostPublicKey: hostPublicKey)
    }

    func connect(
        dualWSSEndpoint _: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionFailed("Dual-WSS transport is unavailable on this session.")
    }

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        let lifetime = CompositeSocketLifetime()
        lifetime.register(
            abort: { Task { await self.close() } },
            waitForClosure: { await self.close() }
        )
        return try await withSocketDeadline(
            deadlineFromNow(seconds: timeoutSeconds),
            lifetime: lifetime
        ) { () async throws(NetworkAdapterError) -> String in
            try await self.connect(dualWSSEndpoint: dualWSSEndpoint, hostPublicKey: hostPublicKey)
        }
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

    func connect(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await connect(endpoint: endpoint, hostPublicKey: hostPublicKey, timeoutSeconds: 5.0)
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await connect(host: host, port: port, hostPublicKey: hostPublicKey, timeoutSeconds: 5.0)
    }
}

actor TailnetPathTransportSession: ClientTransportSession {
    nonisolated let dials: TailnetDialScope
    private let base: any ClientTransportSession
    private let path: TailnetTransportPath
    private var isClosed = false

    init(base: any ClientTransportSession, dials: TailnetDialScope) {
        self.base = base
        self.dials = dials
        path = dials.transportPath()
    }

    func pair(
        parameters: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        let endpoint = QuicDialEndpoint(host: parameters.host, port: parameters.port)
        return try await dial(endpoint) { () async throws(NetworkAdapterError) -> String in
            try await base.pair(parameters: parameters, onProvisionalSAS: onProvisionalSAS)
        }
    }

    func pair(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey,
        clientName: String,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        try await dial(nil) { () async throws(NetworkAdapterError) -> String in
            try await base.pair(
                dualWSSEndpoint: dualWSSEndpoint,
                hostPublicKey: hostPublicKey,
                preSharedKey: preSharedKey,
                clientName: clientName,
                onProvisionalSAS: onProvisionalSAS
            )
        }
    }

    func connect(endpoint: NWEndpoint, hostPublicKey: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        try await dial(nil) { () async throws(NetworkAdapterError) -> String in
            try await base.connect(endpoint: endpoint, hostPublicKey: hostPublicKey)
        }
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        let endpoint = QuicDialEndpoint(host: host, port: port)
        return try await dial(endpoint) { () async throws(NetworkAdapterError) -> String in
            try await base.connect(host: host, port: port, hostPublicKey: hostPublicKey)
        }
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        let endpoint = QuicDialEndpoint(host: host, port: port)
        return try await dial(endpoint) { () async throws(NetworkAdapterError) -> String in
            try await base.connect(
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
        }
    }

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await dial(nil) { () async throws(NetworkAdapterError) -> String in
            try await base.connect(dualWSSEndpoint: dualWSSEndpoint, hostPublicKey: hostPublicKey)
        }
    }

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        try await dial(nil) { () async throws(NetworkAdapterError) -> String in
            try await base.connect(
                dualWSSEndpoint: dualWSSEndpoint,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
        }
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        try await base.sendFrame(frame)
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        try await base.receiveFrame()
    }

    func flushInboundAudio() async {
        await base.flushInboundAudio()
    }

    func close() async {
        isClosed = true
        await base.close()
        await path.release()
    }

    private func dial(
        _ endpoint: QuicDialEndpoint?,
        _ open: () async throws(NetworkAdapterError) -> String
    ) async throws(NetworkAdapterError) -> String {
        guard !isClosed, !Task.isCancelled else {
            throw .connectionClosed
        }
        await path.use(endpoint)
        guard !isClosed, !Task.isCancelled else {
            await path.release()
            throw .connectionClosed
        }
        do throws(NetworkAdapterError) {
            let sas = try await open()
            guard !isClosed, !Task.isCancelled else {
                await base.close()
                await path.release()
                throw .connectionClosed
            }
            return sas
        } catch {
            await path.release()
            throw error
        }
    }
}

actor LiveClientTransportSession: ClientTransportSession {
    private enum ActiveBackend {
        case quic(ClientQuicTransport)
        case dualWSS(ClientDualWebSocketTransport)

        func close() async {
            switch self {
            case let .quic(quic):
                await quic.close()
            case let .dualWSS(wss):
                await wss.close()
            }
        }
    }

    private let clientStaticKey: NoisePrivateKey
    private let heartbeatPolicy: ControlHeartbeatPolicy
    private var backend: ActiveBackend?
    private var backendGeneration: UInt64 = 0
    private var isClosed = false

    init(
        clientStaticKey: NoisePrivateKey,
        heartbeatPolicy: ControlHeartbeatPolicy = .default
    ) {
        self.clientStaticKey = clientStaticKey
        self.heartbeatPolicy = heartbeatPolicy
    }

    func pair(
        parameters: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        let quic = ClientQuicTransport(clientStaticKey: clientStaticKey)
        return try await runFencedBackend(.quic(quic)) { () async throws(NetworkAdapterError) -> String in
            try await quic.pair(parameters: parameters, onProvisionalSAS: onProvisionalSAS)
        }
    }

    func pair(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey,
        clientName: String,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        let wss = ClientDualWebSocketTransport(
            clientStaticKey: clientStaticKey,
            heartbeatPolicy: heartbeatPolicy
        )
        let ticketID = PairingTicket.deriveTicketID(from: preSharedKey)
        return try await runFencedBackend(.dualWSS(wss)) { () async throws(NetworkAdapterError) -> String in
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
    }

    func connect(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        let quic = ClientQuicTransport(clientStaticKey: clientStaticKey)
        return try await runFencedBackend(.quic(quic)) { () async throws(NetworkAdapterError) -> String in
            try await quic.connect(endpoint: endpoint, hostPublicKey: hostPublicKey)
        }
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await connect(host: host, port: port, hostPublicKey: hostPublicKey, timeoutSeconds: 5.0)
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        let quic = ClientQuicTransport(clientStaticKey: clientStaticKey)
        return try await runFencedBackend(.quic(quic)) { () async throws(NetworkAdapterError) -> String in
            try await quic.connect(
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
        }
    }

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try await connect(dualWSSEndpoint: dualWSSEndpoint, hostPublicKey: hostPublicKey, timeoutSeconds: 15.0)
    }

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        let wss = ClientDualWebSocketTransport(
            clientStaticKey: clientStaticKey,
            heartbeatPolicy: heartbeatPolicy
        )
        return try await runFencedBackend(.dualWSS(wss)) { () async throws(NetworkAdapterError) -> String in
            let result = try await wss.connect(
                endpoint: dualWSSEndpoint,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            return result.shortAuthenticationString
        }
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

    func flushInboundAudio() async {
        switch backend {
        case let .quic(quic):
            await quic.flushInboundAudio()
        case let .dualWSS(wss):
            await wss.flushInboundAudio()
        case nil:
            break
        }
    }

    func close() async {
        isClosed = true
        await closeActiveBackend()
    }

    private func closeActiveBackend() async {
        backendGeneration &+= 1
        let previous = backend
        backend = nil
        await previous?.close()
    }

    private func runFencedBackend(
        _ candidate: ActiveBackend,
        operation: @Sendable () async throws(NetworkAdapterError) -> String
    ) async throws(NetworkAdapterError) -> String {
        guard !isClosed, !Task.isCancelled else {
            await candidate.close()
            throw .connectionClosed
        }
        await closeActiveBackend()
        guard !isClosed, !Task.isCancelled else {
            await candidate.close()
            throw .connectionClosed
        }
        backendGeneration &+= 1
        let generation = backendGeneration
        backend = candidate
        do throws(NetworkAdapterError) {
            let sas = try await operation()
            guard !isClosed, backendGeneration == generation, !Task.isCancelled else {
                await candidate.close()
                if backendGeneration == generation {
                    backend = nil
                }
                throw .connectionClosed
            }
            return sas
        } catch {
            await candidate.close()
            if backendGeneration == generation {
                backend = nil
            }
            throw error
        }
    }
}
