import CoreProtocol
import CryptoNoise
import Foundation
import Network
import Synchronization
import TransportCore

public enum HostStatusAnswer: Equatable, Sendable {
    case reading(HostResourceSnapshot)
    case noAnswer
    case removedFromHost
    case hostTooOld
    case otherVersion(UInt16)
}

public struct HostStatusClient: Sendable {
    struct NearbyMac: Sendable {
        let ask: @Sendable (ShortRequestAttempt, DiscoveredLocalHost) async throws(NetworkAdapterError) -> Void
        let send: @Sendable (
            ShortRequestAttempt,
            DiscoveredLocalHost
        ) async throws(NetworkAdapterError) -> HostStatusMessage
    }

    private enum Address: Sendable {
        case saved(TransportRoute)
        case nearby

        var route: TransportRoute {
            switch self {
            case let .saved(route): route
            case .nearby: .localNetwork(host: "nearby", port: 0)
            }
        }
    }

    private let dialer: ShortRequestDialer<HostStatusMessage>
    private let nearbyMac: NearbyMac?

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
        ), nearbyMac: NearbyMac(ask: { attempt, mac throws(NetworkAdapterError) in
            _ = try await ClientQuicTransport(clientStaticKey: clientStaticKey).probe(
                endpoint: mac.endpoint,
                hostPublicKey: attempt.hostPublicKey,
                timeoutSeconds: attempt.timeoutSeconds
            )
        }, send: { attempt, mac throws(NetworkAdapterError) in
            try await ClientQuicTransport(clientStaticKey: clientStaticKey).askStatus(
                endpoint: mac.endpoint,
                hostPublicKey: attempt.hostPublicKey,
                timeoutSeconds: attempt.timeoutSeconds
            )
        }))
    }

    init(dialer: ShortRequestDialer<HostStatusMessage>, nearbyMac: NearbyMac? = nil) {
        self.dialer = dialer
        self.nearbyMac = nearbyMac
    }

    public func readStatus(
        routes: [TransportRoute],
        findNearby: @escaping @Sendable () async -> DiscoveredLocalHost? = { nil },
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 6
    ) async -> HostStatusAnswer {
        let attempt = ShortRequestAttempt(
            hostPublicKey: hostPublicKey,
            timeoutSeconds: timeoutSeconds,
            canSendFrame: { true }
        )
        return await withTaskGroup(of: HostStatusAnswer.self) { group in
            group.addTask { await firstAnswer(of: routes, findNearby: findNearby, to: attempt) }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                return .noAnswer
            }
            defer { group.cancelAll() }
            return await group.next() ?? .noAnswer
        }
    }

    private func firstAnswer(
        of routes: [TransportRoute],
        findNearby: @escaping @Sendable () async -> DiscoveredLocalHost?,
        to attempt: ShortRequestAttempt
    ) async -> HostStatusAnswer {
        let addresses = routes.filter(\.isLocalNetwork).map(Address.saved) + [.nearby]
            + routes.filter { !$0.isLocalNetwork }.map(Address.saved)
        let found = Mutex<DiscoveredLocalHost?>(nil)
        let answers = await OrderedRouteProbe.answers(
            of: addresses.map(\.route),
            limit: .seconds(attempt.timeoutSeconds)
        ) { index in
            switch addresses[index] {
            case let .saved(route): return await dialer.ask(attempt, on: route)
            case .nearby:
                guard let mac = await findNearby(), !Task.isCancelled else {
                    return .unreachable(.timedOut)
                }
                found.withLock { $0 = mac }
                return await ask(attempt, mac)
            }
        }
        for index in answers.indices {
            switch addresses[index] {
            case let .saved(route):
                if let answer = await HostStatusAnswer(dialer.send(attempt, on: route)) {
                    return answer
                }
            case .nearby:
                if let mac = found.withLock(\.self), let answer = await HostStatusAnswer(send(attempt, to: mac)) {
                    return answer
                }
            }
        }
        return .noAnswer
    }

    private func ask(_ attempt: ShortRequestAttempt, _ mac: DiscoveredLocalHost) async -> RouteDiagnosticStatus {
        do throws(NetworkAdapterError) {
            try await nearbyMac?.ask(attempt, mac)
            return .reachable(latencyMs: 0)
        } catch {
            return ConnectionCheckEngine.status(of: error.heard(over: mac.route))
        }
    }

    private func send(
        _ attempt: ShortRequestAttempt,
        to mac: DiscoveredLocalHost
    ) async -> ShortRequestDialer<HostStatusMessage>.Outcome {
        guard let nearbyMac else {
            return .failure(.unresolvedHost(mac.serviceName))
        }
        do throws(NetworkAdapterError) {
            return try await .success((nearbyMac.send(attempt, mac), mac.route))
        } catch {
            return .failure(.network(error.heard(over: mac.route)))
        }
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
