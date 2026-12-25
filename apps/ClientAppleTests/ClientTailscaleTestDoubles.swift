import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import Synchronization
import TransportCore
@testable import VetroClient

let studioTailnetEndpoint = "ts://studio-vetro.tail1a2b3.ts.net"
let extraTailnetEndpoint = "ts://macbook-vetro.tail1a2b3.ts.net"

func studioTailnetRoute() throws -> TransportRoute {
    try .tailnet(TailnetRoute.parse(studioTailnetEndpoint))
}

func fixedTailnetDialEndpoint(host: String, port: UInt16) -> TailnetDialEndpointResolver {
    { _ in QuicDialEndpoint(host: host, port: port) }
}

final class FirstSenderPacketPaths: Sendable {
    private struct Paths {
        var nextPort: UInt16 = FirstSenderPacketPaths.firstPort
        var senders: [UInt16: UUID] = [:]
    }

    private static let firstPort: UInt16 = 50001
    private let paths = Mutex(Paths())

    func open() -> QuicDialEndpoint {
        let port = paths.withLock { paths in
            defer { paths.nextPort += 1 }
            return paths.nextPort
        }
        return QuicDialEndpoint(host: "127.0.0.1", port: port)
    }

    func send(from sender: UUID, toPort port: UInt16) throws(NetworkAdapterError) {
        let isAdmitted = paths.withLock { paths in
            guard (Self.firstPort ..< paths.nextPort).contains(port) else {
                return false
            }
            let first = paths.senders[port, default: sender]
            paths.senders[port] = first
            return first == sender
        }
        guard isAdmitted else {
            throw .requestTimedOut
        }
    }
}

actor PacketPathFailoverTransport: ClientTransportSession {
    private static let admittedHost = "admitted-path"
    private let paths: FirstSenderPacketPaths
    private let host: ScriptedFailoverTransport

    init(paths: FirstSenderPacketPaths, hostName: String) {
        self.paths = paths
        host = ScriptedFailoverTransport(behaviorByTarget: ["\(Self.admittedHost):0": .succeed(welcomeHost: hostName)])
    }

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionFailed("pairing is not scripted")
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        throw .connectionFailed("no Bonjour route")
    }

    func connect(
        host _: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        try paths.send(from: UUID(), toPort: port)
        return try await host.connect(host: Self.admittedHost, port: 0, hostPublicKey: hostPublicKey)
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        try await host.sendFrame(frame)
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        try await host.receiveFrame()
    }

    func close() async {
        await host.close()
    }
}

actor RecordingRouteTransport: ClientTransportSession {
    struct DialAttempt: Equatable, Sendable {
        let host: String
        let port: UInt16
    }

    private(set) var pairAttempts: [DialAttempt] = []
    private(set) var connectAttempts: [DialAttempt] = []
    private(set) var sentFrames: [WireFrame] = []
    private(set) var closeCount = 0

    private let failHosts: [String: NetworkAdapterError]
    private let onAttemptHost: (@Sendable (String) -> Void)?
    private var incomingFrames: [WireFrame]
    private var holdNextConnect: Bool
    private var connectEnteredContinuation: CheckedContinuation<Void, Never>?
    private var connectReleaseContinuation: CheckedContinuation<Void, Never>?
    private var receiveContinuation: CheckedContinuation<WireFrame, Error>?
    private var receiveWaitWaiters: [CheckedContinuation<Void, Never>] = []

    init(
        failHosts: [String: NetworkAdapterError] = [:],
        incomingFrames: [WireFrame] = [],
        holdNextConnect: Bool = false,
        onAttemptHost: (@Sendable (String) -> Void)? = nil
    ) {
        self.failHosts = failHosts
        self.onAttemptHost = onAttemptHost
        self.incomingFrames = incomingFrames
        self.holdNextConnect = holdNextConnect
    }

    func waitForConnectEntry() async {
        if !connectAttempts.isEmpty {
            return
        }
        await withCheckedContinuation { continuation in
            connectEnteredContinuation = continuation
        }
    }

    func waitUntilReceiveWaits() async {
        if receiveContinuation != nil {
            return
        }
        await withCheckedContinuation { continuation in
            receiveWaitWaiters.append(continuation)
        }
    }

    func releaseHeldConnect() {
        holdNextConnect = false
        connectReleaseContinuation?.resume()
        connectReleaseContinuation = nil
    }

    func pair(
        parameters: TransportPairingParameters,
        onProvisionalSAS: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        pairAttempts.append(DialAttempt(host: parameters.host, port: parameters.port))
        onAttemptHost?(parameters.host)
        let failure = failHosts[parameters.host]
        if let failure, failure.isAddressReachabilityFailure {
            throw failure
        }
        await onProvisionalSAS?("123-456")
        if let failure {
            throw failure
        }
        return "123-456"
    }

    func connect(
        endpoint: NWEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        connectAttempts.append(DialAttempt(host: "\(endpoint)", port: 0))
        return "123-456"
    }

    func connect(
        host: String,
        port: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        connectAttempts.append(DialAttempt(host: host, port: port))
        onAttemptHost?(host)
        connectEnteredContinuation?.resume()
        connectEnteredContinuation = nil
        if holdNextConnect {
            await withCheckedContinuation { continuation in
                connectReleaseContinuation = continuation
            }
        }
        if let error = failHosts[host] {
            throw error
        }
        return "123-456"
    }

    func connect(
        dualWSSEndpoint: DualWebSocketEndpoint,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        onAttemptHost?(dualWSSEndpoint.baseURL.host() ?? "")
        return "123-456"
    }

    func sendFrame(_ frame: WireFrame) async throws(NetworkAdapterError) {
        sentFrames.append(frame)
    }

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        if !incomingFrames.isEmpty {
            return incomingFrames.removeFirst()
        }
        do {
            return try await withCheckedThrowingContinuation { continuation in
                receiveContinuation = continuation
                let waiters = receiveWaitWaiters
                receiveWaitWaiters = []
                for waiter in waiters {
                    waiter.resume()
                }
            }
        } catch let error as NetworkAdapterError {
            throw error
        } catch {
            throw .connectionClosed
        }
    }

    func close() async {
        closeCount += 1
        receiveContinuation?.resume(throwing: NetworkAdapterError.connectionClosed)
        receiveContinuation = nil
    }
}

actor LifecycleGate {
    private var entered = false
    private var released = false
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func enterAndWait() async {
        entered = true
        for waiter in enteredWaiters {
            waiter.resume()
        }
        enteredWaiters.removeAll()
        if released {
            return
        }
        await withCheckedContinuation { continuation in
            if released {
                continuation.resume()
            } else {
                releaseWaiters.append(continuation)
            }
        }
    }

    func waitUntilEntered() async {
        if entered {
            return
        }
        await withCheckedContinuation { continuation in
            if entered {
                continuation.resume()
            } else {
                enteredWaiters.append(continuation)
            }
        }
    }

    func release() {
        released = true
        for waiter in releaseWaiters {
            waiter.resume()
        }
        releaseWaiters.removeAll()
    }
}

actor CountingBaseTransport: ClientTransportSession {
    private(set) var connectCallCount = 0

    func pair(
        parameters _: TransportPairingParameters,
        onProvisionalSAS _: ClientQuicTransport.ProvisionalSASObserver?
    ) async throws(NetworkAdapterError) -> String {
        throw .connectionClosed
    }

    func connect(endpoint _: NWEndpoint, hostPublicKey _: NoisePublicKey) async throws(NetworkAdapterError) -> String {
        connectCallCount += 1
        return "111111"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey
    ) async throws(NetworkAdapterError) -> String {
        connectCallCount += 1
        return "111111"
    }

    func connect(
        host _: String,
        port _: UInt16,
        hostPublicKey _: NoisePublicKey,
        timeoutSeconds _: TimeInterval
    ) async throws(NetworkAdapterError) -> String {
        connectCallCount += 1
        return "111111"
    }

    func sendFrame(_: WireFrame) async throws(NetworkAdapterError) {}

    func receiveFrame() async throws(NetworkAdapterError) -> WireFrame {
        throw .connectionClosed
    }

    func close() async {}
}
