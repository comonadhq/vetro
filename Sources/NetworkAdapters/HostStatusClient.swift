import CoreProtocol
import CryptoNoise
import Foundation
import Network
import TransportCore

public enum HostStatusAnswer: Equatable, Sendable {
    case reading(HostResourceSnapshot)
    case noAnswer
    case removedFromHost
    case hostTooOld
    case otherVersion(UInt16)
}

public struct HostStatusClient: Sendable {
    private let dialer: ShortRequestDialer<HostStatusMessage>

    public init(
        clientStaticKey: NoisePrivateKey,
        hostAddressResolver: @escaping ConnectionCheckEngine.HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver,
        cloudflareAuthProvider: @escaping ConnectionCheckEngine.CloudflareAuthProvider,
        nearbyMacs: NearbyMacUpdates? = nil
    ) {
        self.init(dialer: ShortRequestDialer(
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: tailnetDialEndpoint,
            cloudflareAuthProvider: cloudflareAuthProvider,
            addressCheck: ConnectionCheckEngine(
                clientStaticKey: clientStaticKey,
                hostAddressResolver: hostAddressResolver,
                tailnetDialEndpoint: tailnetDialEndpoint,
                cloudflareAuthProvider: cloudflareAuthProvider
            ),
            nearbyMacs: nearbyMacs.map { updates in
                NearbyMacs(
                    updates: updates,
                    ask: NearbyMacs<HostStatusMessage>.question(clientStaticKey: clientStaticKey),
                    send: { attempt, mac throws(NetworkAdapterError) in
                        try await ClientQuicTransport(clientStaticKey: clientStaticKey).askStatus(
                            endpoint: mac.endpoint,
                            hostPublicKey: attempt.hostPublicKey,
                            timeoutSeconds: attempt.timeoutSeconds
                        )
                    }
                )
            },
            sendQUIC: { attempt, host, port throws(NetworkAdapterError) in
                try await ClientQuicTransport(clientStaticKey: clientStaticKey).askStatus(
                    host: host,
                    port: port,
                    hostPublicKey: attempt.hostPublicKey,
                    timeoutSeconds: attempt.timeoutSeconds
                )
            },
            sendDualWSS: { attempt, route, auth throws(NetworkAdapterError) in
                try await ClientDualWebSocketTransport(clientStaticKey: clientStaticKey).askStatus(
                    endpoint: DualWebSocketEndpoint(route: route, auth: auth),
                    hostPublicKey: attempt.hostPublicKey,
                    timeoutSeconds: attempt.timeoutSeconds
                )
            }
        ))
    }

    init(dialer: ShortRequestDialer<HostStatusMessage>) {
        self.dialer = dialer
    }

    public func readStatus(
        routes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 6
    ) async -> HostStatusAnswer {
        let attempt = ShortRequestAttempt(
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds,
            canSendFrame: { true }
        )
        return await withTaskGroup(of: HostStatusAnswer.self) { group in
            group.addTask { await firstAnswer(of: routes, to: attempt) }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                return .noAnswer
            }
            defer { group.cancelAll() }
            return await group.next() ?? .noAnswer
        }
    }

    private func firstAnswer(of routes: [TransportRoute], to attempt: ShortRequestAttempt) async -> HostStatusAnswer {
        for address in await dialer.search(routes, for: attempt).addresses {
            if let answer = await HostStatusAnswer(dialer.send(attempt, to: address)) {
                return answer
            }
        }
        return .noAnswer
    }
}

private extension HostStatusAnswer {
    init?(_ outcome: ShortRequestDialer<HostStatusMessage>.Outcome) {
        switch outcome {
        case let .success((.reading(_, snapshot), _)): self = .reading(snapshot)
        case .success, .failure(.network(.peerPersistenceFailed)): self = .noAnswer
        case .failure(.network(.unauthorizedPeer)): self = .removedFromHost
        case .failure(.network(.hostDoesNotSupportQuickPower)): self = .hostTooOld
        case let .failure(.network(.protocolViolation(.unsupportedProtocolVersion(version)))):
            self = .otherVersion(version)
        case .failure: return nil
        }
    }
}

extension ClientQuicTransport {
    func askStatus(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> HostStatusMessage {
        try await askStatus(
            endpoint: quicEndpoint(host: host, port: port),
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds
        )
    }

    func askStatus(
        endpoint: NWEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> HostStatusMessage {
        let requestID = UUID()
        return try await sendShortRequest(
            .status(requestID: requestID),
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds
        ).statusAnswer(to: requestID)
    }
}

extension ClientDualWebSocketTransport {
    func askStatus(
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async throws(NetworkAdapterError) -> HostStatusMessage {
        let requestID = UUID()
        return try await sendShortRequest(
            .status(requestID: requestID),
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds
        ).statusAnswer(to: requestID)
    }
}

private extension ControlMessage {
    func statusAnswer(to requestID: UUID) throws(NetworkAdapterError) -> HostStatusMessage {
        switch self {
        case .hostStatus(.reading(requestID, let snapshot)): .reading(requestID: requestID, snapshot)
        case .hostStatus(.notReady(requestID)): .notReady(requestID: requestID)
        default: throw .protocolViolation(.invalidState(expected: "statusAnswer", actual: "otherControl"))
        }
    }
}
