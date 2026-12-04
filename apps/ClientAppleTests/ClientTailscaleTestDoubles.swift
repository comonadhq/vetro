import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import TransportCore
@testable import VetroClient

let studioTailnetEndpoint = "ts://studio-vetro.tail1a2b3.ts.net"

func studioTailnetRoute() throws -> TransportRoute {
    try .tailnet(TailnetRoute.parse(studioTailnetEndpoint))
}

func fixedTailnetDialEndpoint(host: String, port: UInt16) -> TailnetDialEndpointResolver {
    { _ in QuicDialEndpoint(host: host, port: port) }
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
        if let onProvisionalSAS {
            await onProvisionalSAS("123-456")
        }
        if let error = failHosts[parameters.host] {
            throw error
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
