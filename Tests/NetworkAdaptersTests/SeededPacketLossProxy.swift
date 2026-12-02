import Foundation
import Network
import NetworkAdapters
import Synchronization

struct SplitMix64Generator: Sendable {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct DeterministicBlockLossSchedule: Sendable {
    let blockSize: Int
    private var rng: SplitMix64Generator
    private var packetIndexInBlock = 0
    private var dropIndexInCurrentBlock: Int

    init(seed: UInt64, blockSize: Int = 50) {
        self.blockSize = max(1, blockSize)
        var generator = SplitMix64Generator(seed: seed)
        dropIndexInCurrentBlock = Int(generator.next() % UInt64(max(1, blockSize)))
        rng = generator
    }

    mutating func shouldSimulatePacketLoss() -> Bool {
        let shouldDrop = packetIndexInBlock == dropIndexInCurrentBlock
        packetIndexInBlock += 1
        if packetIndexInBlock >= blockSize {
            packetIndexInBlock = 0
            dropIndexInCurrentBlock = Int(rng.next() % UInt64(blockSize))
        }
        return shouldDrop
    }
}

struct ProxyImpairmentStats: Equatable, Sendable {
    let clientToHostPackets: Int
    let clientToHostSimulatedDrops: Int
    let hostToClientPackets: Int
    let hostToClientSimulatedDrops: Int
}

final class SeededPacketLossProxy: Sendable {
    private struct State {
        var listener: NWListener?
        var connections: [NWConnection] = []
        var impairmentEnabled = false
        var c2hSchedule: DeterministicBlockLossSchedule
        var h2cSchedule: DeterministicBlockLossSchedule
        var c2hPackets = 0
        var c2hDrops = 0
        var h2cPackets = 0
        var h2cDrops = 0
    }

    private let targetPort: UInt16
    private let retransmitDelay: Duration
    private let queue = DispatchQueue(label: "uk.co.comonad.vetro.test.loss-proxy")
    private let state: Mutex<State>

    init(
        targetPort: UInt16,
        seed: UInt64 = 20_261_202,
        blockSize: Int = 50,
        retransmitDelay: Duration = .milliseconds(15)
    ) {
        self.targetPort = targetPort
        self.retransmitDelay = retransmitDelay
        state = Mutex(
            State(
                c2hSchedule: DeterministicBlockLossSchedule(seed: seed, blockSize: blockSize),
                h2cSchedule: DeterministicBlockLossSchedule(seed: seed ^ 0xA5A5_5A5A_1234_5678, blockSize: blockSize)
            )
        )
    }

    func setImpairmentEnabled(_ enabled: Bool) {
        state.withLock { $0.impairmentEnabled = enabled }
    }

    func stats() -> ProxyImpairmentStats {
        state.withLock { current in
            ProxyImpairmentStats(
                clientToHostPackets: current.c2hPackets,
                clientToHostSimulatedDrops: current.c2hDrops,
                hostToClientPackets: current.h2cPackets,
                hostToClientSimulatedDrops: current.h2cDrops
            )
        }
    }

    func start() async throws -> UInt16 {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        let listener = try NWListener(using: params, on: .any)
        state.withLock { $0.listener = listener }
        listener.newConnectionHandler = { [weak self] inbound in
            self?.handleInboundConnection(inbound)
        }
        return try await withCheckedThrowingContinuation { continuation in
            let settled = Mutex(false)
            listener.stateUpdateHandler = { nextState in
                switch nextState {
                case .ready:
                    guard settled.withLock({ let was = $0
                        $0 = true
                        return !was }) else { return }
                    if let port = listener.port?.rawValue {
                        continuation.resume(returning: port)
                    } else {
                        continuation.resume(throwing: NetworkAdapterError.listenerFailed("Missing proxy port"))
                    }
                case let .failed(error):
                    guard settled.withLock({ let was = $0
                        $0 = true
                        return !was }) else { return }
                    continuation.resume(throwing: NetworkAdapterError.listenerFailed("\(error)"))
                case .cancelled:
                    guard settled.withLock({ let was = $0
                        $0 = true
                        return !was }) else { return }
                    continuation.resume(throwing: NetworkAdapterError.connectionClosed)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        let (listener, connections) = state.withLock { current -> (NWListener?, [NWConnection]) in
            let l = current.listener
            let c = current.connections
            current.listener = nil
            current.connections.removeAll()
            return (l, c)
        }
        listener?.cancel()
        for conn in connections {
            conn.cancel()
        }
    }

    private func handleInboundConnection(_ inbound: NWConnection) {
        guard let upstreamPort = NWEndpoint.Port(rawValue: targetPort) else {
            inbound.cancel()
            return
        }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        let upstream = NWConnection(host: .ipv4(.loopback), port: upstreamPort, using: params)
        state.withLock {
            $0.connections.append(inbound)
            $0.connections.append(upstream)
        }
        inbound.start(queue: queue)
        upstream.start(queue: queue)
        pump(from: inbound, to: upstream, isClientToHost: true)
        pump(from: upstream, to: inbound, isClientToHost: false)
    }

    private func pump(from source: NWConnection, to destination: NWConnection, isClientToHost: Bool) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self else {
                source.cancel()
                destination.cancel()
                return
            }
            if let data, !data.isEmpty {
                let shouldDelay = self.recordAndCheckLoss(isClientToHost: isClientToHost)
                let forward: @Sendable () -> Void = {
                    destination.send(content: data, completion: .contentProcessed { sendError in
                        if sendError != nil || isComplete {
                            source.cancel()
                            destination.cancel()
                            return
                        }
                        self.pump(from: source, to: destination, isClientToHost: isClientToHost)
                    })
                }
                if shouldDelay {
                    let delayNs = self.retransmitDelay.components.seconds * 1_000_000_000
                        + self.retransmitDelay.components.attoseconds / 1_000_000_000
                    self.queue.asyncAfter(deadline: .now() + .nanoseconds(Int(delayNs)), execute: forward)
                } else {
                    forward()
                }
                return
            }
            if isComplete || error != nil {
                source.cancel()
                destination.cancel()
            } else {
                self.pump(from: source, to: destination, isClientToHost: isClientToHost)
            }
        }
    }

    private func recordAndCheckLoss(isClientToHost: Bool) -> Bool {
        state.withLock { current in
            guard current.impairmentEnabled else {
                return false
            }
            if isClientToHost {
                current.c2hPackets += 1
                let drop = current.c2hSchedule.shouldSimulatePacketLoss()
                if drop {
                    current.c2hDrops += 1
                }
                return drop
            }
            current.h2cPackets += 1
            let drop = current.h2cSchedule.shouldSimulatePacketLoss()
            if drop {
                current.h2cDrops += 1
            }
            return drop
        }
    }
}
