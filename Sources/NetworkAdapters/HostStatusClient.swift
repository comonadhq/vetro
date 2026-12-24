import CoreProtocol
import CryptoNoise
import Foundation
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
        cloudflareAuthProvider: @escaping ConnectionCheckEngine.CloudflareAuthProvider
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
        for index in await dialer.answers(of: routes, to: attempt).indices {
            switch await dialer.send(attempt, on: routes[index]) {
            case let .success((.reading(_, snapshot), _)): return .reading(snapshot)
            case .success: return .noAnswer
            case let .failure(failure):
                if let decision = HostStatusAnswer(decisionIn: failure) {
                    return decision
                }
            }
        }
        return .noAnswer
    }
}

private extension HostStatusAnswer {
    init?(decisionIn failure: ShortRequestFailure) {
        switch failure {
        case .network(.unauthorizedPeer): self = .removedFromHost
        case .network(.hostDoesNotSupportQuickPower): self = .hostTooOld
        case let .network(.protocolViolation(.unsupportedProtocolVersion(version))): self = .otherVersion(version)
        case .network(.peerPersistenceFailed): self = .noAnswer
        case .cancelled, .timedOut, .noTailnetEndpoint, .unresolvedHost, .network: return nil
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
        let requestID = UUID()
        return try await sendShortRequest(
            .status(requestID: requestID),
            endpoint: quicEndpoint(host: host, port: port),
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
