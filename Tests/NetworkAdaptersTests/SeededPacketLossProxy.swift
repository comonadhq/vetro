import Foundation
import Network
import Synchronization
@testable import NetworkAdapters

struct ProxyImpairmentStats: Equatable, Sendable {
    let clientToHostPackets: Int
    let clientToHostDroppedPackets: Int
    let clientToHostRetransmissions: Int
    let hostToClientPackets: Int
    let hostToClientDroppedPackets: Int
    let hostToClientRetransmissions: Int

    var clientToHostDropRate: Double {
        clientToHostPackets > 0 ? Double(clientToHostDroppedPackets) / Double(clientToHostPackets) : 0
    }

    var hostToClientDropRate: Double {
        hostToClientPackets > 0 ? Double(hostToClientDroppedPackets) / Double(hostToClientPackets) : 0
    }
}

final class SeededPacketLossProxy: @unchecked Sendable {
    fileprivate struct InFlightPacket {
        let encoded: Data
        var lastSentAt: ContinuousClock.Instant
    }

    fileprivate struct StreamARQState {
        var tcpConnection: NWConnection
        var nextSendSeq: UInt32 = 0
        var inFlight: [UInt32: InFlightPacket] = [:]
        var nextExpectedRecvSeq: UInt32 = 0
        var reorderBuffer: [UInt32: Data] = [:]
        var pendingTCPWrites: [Data] = []
        var isWritingTCP = false
        var isClosed = false
    }

    private struct Metrics {
        var impairmentEnabled = false
        var c2hSchedule: DeterministicBlockLossSchedule
        var h2cSchedule: DeterministicBlockLossSchedule
        var c2hPackets = 0
        var c2hDrops = 0
        var c2hRetransmits = 0
        var h2cPackets = 0
        var h2cDrops = 0
        var h2cRetransmits = 0
    }

    private let targetPort: UInt16
    private let retransmitTimeout: Duration
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.loss-proxy")
    private let metrics: Mutex<Metrics>

    private var listener: NWListener?
    private var clientSideUDP: LoopbackUDPSocket?
    private var hostSideUDP: LoopbackUDPSocket?
    private var retransmitTimer: DispatchSourceTimer?
    private var nextConnID: UInt32 = 1
    private var clientStreams: [UInt32: StreamARQState] = [:]
    private var hostStreams: [UInt32: StreamARQState] = [:]

    init(
        targetPort: UInt16,
        seed: UInt64 = 20_261_202,
        blockSize: Int = 50,
        retransmitTimeout: Duration = .milliseconds(18)
    ) {
        self.targetPort = targetPort
        self.retransmitTimeout = retransmitTimeout
        metrics = Mutex(
            Metrics(
                c2hSchedule: DeterministicBlockLossSchedule(seed: seed, blockSize: blockSize),
                h2cSchedule: DeterministicBlockLossSchedule(seed: seed ^ 0xA5A5_5A5A_1234_5678, blockSize: blockSize)
            )
        )
    }

    func setImpairmentEnabled(_ enabled: Bool) {
        metrics.withLock { $0.impairmentEnabled = enabled }
    }

    func stats() -> ProxyImpairmentStats {
        metrics.withLock { current in
            ProxyImpairmentStats(
                clientToHostPackets: current.c2hPackets,
                clientToHostDroppedPackets: current.c2hDrops,
                clientToHostRetransmissions: current.c2hRetransmits,
                hostToClientPackets: current.h2cPackets,
                hostToClientDroppedPackets: current.h2cDrops,
                hostToClientRetransmissions: current.h2cRetransmits
            )
        }
    }

    func start() async throws -> UInt16 {
        try queue.sync {
            clientSideUDP = try LoopbackUDPSocket(queue: queue) { [weak self] data in
                self?.handleIncomingUDP(data, onClientSide: true)
            }
            hostSideUDP = try LoopbackUDPSocket(queue: queue) { [weak self] data in
                self?.handleIncomingUDP(data, onClientSide: false)
            }
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            timer.schedule(
                deadline: .now() + .milliseconds(4),
                repeating: .milliseconds(4),
                leeway: .milliseconds(1)
            )
            timer.setEventHandler { [weak self] in
                self?.tickRetransmits()
            }
            retransmitTimer = timer
            timer.resume()
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        queue.sync { self.listener = listener }
        listener.newConnectionHandler = { [weak self] inbound in
            self?.acceptClientTCP(inbound)
        }
        return try await startListenerAndAwaitPort(listener, queue: queue)
    }

    func stop() {
        queue.sync {
            retransmitTimer?.cancel()
            retransmitTimer = nil
            listener?.cancel()
            listener = nil
            for stream in clientStreams.values {
                stream.tcpConnection.stateUpdateHandler = nil
                stream.tcpConnection.cancel()
            }
            for stream in hostStreams.values {
                stream.tcpConnection.stateUpdateHandler = nil
                stream.tcpConnection.cancel()
            }
            clientStreams.removeAll()
            hostStreams.removeAll()
            clientSideUDP?.close()
            hostSideUDP?.close()
            clientSideUDP = nil
            hostSideUDP = nil
        }
    }
}

private extension SeededPacketLossProxy {
    func acceptClientTCP(_ inbound: NWConnection) {
        guard let upstreamPort = NWEndpoint.Port(rawValue: targetPort) else {
            inbound.cancel()
            return
        }
        let connID = nextConnID
        nextConnID &+= 1

        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let upstream = NWConnection(host: .ipv4(.loopback), port: upstreamPort, using: NWParameters(tls: nil, tcp: tcp))
        clientStreams[connID] = StreamARQState(tcpConnection: inbound)
        hostStreams[connID] = StreamARQState(tcpConnection: upstream)

        installFailureHandler(on: inbound, connID: connID, fromClientSide: true)
        installFailureHandler(on: upstream, connID: connID, fromClientSide: false)
        inbound.start(queue: queue)
        upstream.start(queue: queue)
        pumpTCP(connID: connID, fromClientSide: true)
        pumpTCP(connID: connID, fromClientSide: false)
    }

    func installFailureHandler(on connection: NWConnection, connID: UInt32, fromClientSide: Bool) {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .waiting:
                self?.sendClosePacket(connID: connID, fromClientSide: fromClientSide)
                self?.closeStream(connID: connID, onClientSide: fromClientSide)
            case .setup, .preparing, .ready, .cancelled:
                break
            @unknown default:
                break
            }
        }
    }

    func pumpTCP(connID: UInt32, fromClientSide: Bool) {
        guard let conn = (fromClientSide ? clientStreams[connID] : hostStreams[connID])?.tcpConnection else {
            return
        }
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self else {
                conn.cancel()
                return
            }
            if let data, !data.isEmpty {
                self.sendSegmentedData(data, connID: connID, fromClientSide: fromClientSide)
            }
            if isComplete || error != nil {
                self.sendClosePacket(connID: connID, fromClientSide: fromClientSide)
                self.closeStream(connID: connID, onClientSide: fromClientSide)
            } else {
                self.pumpTCP(connID: connID, fromClientSide: fromClientSide)
            }
        }
    }

    func sendSegmentedData(_ data: Data, connID: UInt32, fromClientSide: Bool) {
        var offset = data.startIndex
        while offset < data.endIndex {
            let next = data.index(offset, offsetBy: DatagramPacket.maxPayloadBytes, limitedBy: data.endIndex)
                ?? data.endIndex
            let chunk = Data(data[offset ..< next])
            offset = next
            let seq: UInt32
            if fromClientSide {
                guard var state = clientStreams[connID], !state.isClosed else { return }
                seq = state.nextSendSeq
                state.nextSendSeq &+= 1
                let encoded = DatagramPacket(kind: .data, connID: connID, seq: seq, payload: chunk).encode()
                state.inFlight[seq] = InFlightPacket(encoded: encoded, lastSentAt: .now)
                clientStreams[connID] = state
                transmitDatagram(encoded, isClientToHost: true, isRetransmit: false)
            } else {
                guard var state = hostStreams[connID], !state.isClosed else { return }
                seq = state.nextSendSeq
                state.nextSendSeq &+= 1
                let encoded = DatagramPacket(kind: .data, connID: connID, seq: seq, payload: chunk).encode()
                state.inFlight[seq] = InFlightPacket(encoded: encoded, lastSentAt: .now)
                hostStreams[connID] = state
                transmitDatagram(encoded, isClientToHost: false, isRetransmit: false)
            }
        }
    }

    func sendClosePacket(connID: UInt32, fromClientSide: Bool) {
        let encoded = DatagramPacket(kind: .close, connID: connID, seq: 0, payload: Data()).encode()
        if fromClientSide, let destPort = hostSideUDP?.port {
            clientSideUDP?.send(encoded, toPort: destPort)
        } else if !fromClientSide, let destPort = clientSideUDP?.port {
            hostSideUDP?.send(encoded, toPort: destPort)
        }
    }

    func handleIncomingUDP(_ raw: Data, onClientSide: Bool) {
        guard let packet = DatagramPacket.decode(raw) else {
            return
        }
        switch packet.kind {
        case .ack:
            if onClientSide {
                clientStreams[packet.connID]?.inFlight.removeValue(forKey: packet.seq)
            } else {
                hostStreams[packet.connID]?.inFlight.removeValue(forKey: packet.seq)
            }
        case .close:
            closeStream(connID: packet.connID, onClientSide: onClientSide)
        case .data:
            let ack = DatagramPacket(kind: .ack, connID: packet.connID, seq: packet.seq, payload: Data()).encode()
            transmitDatagram(ack, isClientToHost: onClientSide, isRetransmit: false)
            deliverOrderedData(packet, onClientSide: onClientSide)
        }
    }

    func deliverOrderedData(_ packet: DatagramPacket, onClientSide: Bool) {
        let table = onClientSide ? clientStreams : hostStreams
        guard var state = table[packet.connID], !state.isClosed else {
            return
        }
        if packet.seq >= state.nextExpectedRecvSeq {
            state.reorderBuffer[packet.seq] = packet.payload
            while let nextData = state.reorderBuffer.removeValue(forKey: state.nextExpectedRecvSeq) {
                state.pendingTCPWrites.append(nextData)
                state.nextExpectedRecvSeq &+= 1
            }
        }
        let shouldKickWriter = !state.isWritingTCP && !state.pendingTCPWrites.isEmpty
        if shouldKickWriter {
            state.isWritingTCP = true
        }
        if onClientSide {
            clientStreams[packet.connID] = state
        } else {
            hostStreams[packet.connID] = state
        }
        if shouldKickWriter {
            drainTCPWrites(connID: packet.connID, onClientSide: onClientSide)
        }
    }

    func drainTCPWrites(connID: UInt32, onClientSide: Bool) {
        let state = onClientSide ? clientStreams[connID] : hostStreams[connID]
        guard var current = state, !current.isClosed else {
            return
        }
        guard !current.pendingTCPWrites.isEmpty else {
            current.isWritingTCP = false
            if onClientSide {
                clientStreams[connID] = current
            } else {
                hostStreams[connID] = current
            }
            return
        }
        let chunk = current.pendingTCPWrites.removeFirst()
        let connection = current.tcpConnection
        if onClientSide {
            clientStreams[connID] = current
        } else {
            hostStreams[connID] = current
        }
        connection.send(content: chunk, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil {
                self.sendClosePacket(connID: connID, fromClientSide: onClientSide)
                self.closeStream(connID: connID, onClientSide: onClientSide)
                return
            }
            self.drainTCPWrites(connID: connID, onClientSide: onClientSide)
        })
    }

    func tickRetransmits() {
        let now = ContinuousClock.now
        retransmitExpired(in: &clientStreams, isClientToHost: true, now: now)
        retransmitExpired(in: &hostStreams, isClientToHost: false, now: now)
    }

    func retransmitExpired(
        in streams: inout [UInt32: StreamARQState],
        isClientToHost: Bool,
        now: ContinuousClock.Instant
    ) {
        for connID in Array(streams.keys) {
            guard var state = streams[connID], !state.isClosed, !state.inFlight.isEmpty else {
                continue
            }
            for seq in state.inFlight.keys.sorted() {
                guard var entry = state.inFlight[seq], now - entry.lastSentAt >= retransmitTimeout else {
                    continue
                }
                entry.lastSentAt = now
                state.inFlight[seq] = entry
                transmitDatagram(entry.encoded, isClientToHost: isClientToHost, isRetransmit: true)
            }
            streams[connID] = state
        }
    }

    func transmitDatagram(_ encoded: Data, isClientToHost: Bool, isRetransmit: Bool) {
        let shouldDrop = metrics.withLock { current -> Bool in
            if isRetransmit {
                if isClientToHost {
                    current.c2hRetransmits += 1
                } else {
                    current.h2cRetransmits += 1
                }
            }
            guard current.impairmentEnabled else {
                return false
            }
            if isClientToHost {
                current.c2hPackets += 1
                if current.c2hSchedule.shouldDropPacket() {
                    current.c2hDrops += 1
                    return true
                }
                return false
            }
            current.h2cPackets += 1
            if current.h2cSchedule.shouldDropPacket() {
                current.h2cDrops += 1
                return true
            }
            return false
        }
        guard !shouldDrop else {
            return
        }
        if isClientToHost, let destPort = hostSideUDP?.port {
            clientSideUDP?.send(encoded, toPort: destPort)
        } else if !isClientToHost, let destPort = clientSideUDP?.port {
            hostSideUDP?.send(encoded, toPort: destPort)
        }
    }

    func closeStream(connID: UInt32, onClientSide: Bool) {
        if onClientSide {
            if var state = clientStreams.removeValue(forKey: connID) {
                state.isClosed = true
                state.tcpConnection.stateUpdateHandler = nil
                state.tcpConnection.cancel()
            }
        } else if var state = hostStreams.removeValue(forKey: connID) {
            state.isClosed = true
            state.tcpConnection.stateUpdateHandler = nil
            state.tcpConnection.cancel()
        }
    }
}
