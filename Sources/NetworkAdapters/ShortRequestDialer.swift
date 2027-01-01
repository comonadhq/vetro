import CryptoNoise
import Foundation
import Synchronization
import TransportCore

struct ShortRequestAttempt: Sendable {
    let hostPublicKey: NoisePublicKey
    let timeoutSeconds: TimeInterval
    let replySeconds: TimeInterval
    let canSendFrame: @Sendable () async -> Bool

    init(
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval,
        replySeconds: TimeInterval? = nil,
        canSendFrame: @escaping @Sendable () async -> Bool
    ) {
        self.hostPublicKey = hostPublicKey
        self.timeoutSeconds = timeoutSeconds
        self.replySeconds = replySeconds ?? timeoutSeconds
        self.canSendFrame = canSendFrame
    }

    func limited(to seconds: TimeInterval) -> Self {
        Self(
            hostPublicKey: hostPublicKey,
            timeoutSeconds: min(timeoutSeconds, seconds),
            replySeconds: replySeconds,
            canSendFrame: canSendFrame
        )
    }
}

enum ShortRequestFailure: Error, Equatable, Sendable {
    case cancelled
    case timedOut
    case noTailnetEndpoint
    case unresolvedHost(String)
    case network(NetworkAdapterError)
}

enum ShortRequestAddress: Sendable {
    case saved(TransportRoute)
    case nearby(DiscoveredLocalHost)
}

struct ShortRequestSearch: Sendable {
    let addresses: [ShortRequestAddress]
    var failures: [RouteDiagnosticStatus] = []
}

struct ShortRequestDialer<Reply: Sendable>: Sendable {
    typealias Outcome = Result<(reply: Reply, route: TransportRoute), ShortRequestFailure>
    typealias QUICSender = @Sendable (ShortRequestAttempt, String, UInt16) async throws(NetworkAdapterError) -> Reply
    typealias DualWSSSender = @Sendable (
        ShortRequestAttempt,
        TransportRoute,
        CloudflareTunnelAuth
    ) async throws(NetworkAdapterError) -> Reply

    let hostAddressResolver: ConnectionCheckEngine.HostAddressResolver
    let tailnetDialEndpoint: TailnetDialEndpointResolver
    let cloudflareAuthProvider: ConnectionCheckEngine.CloudflareAuthProvider
    var addressCheck: ConnectionCheckEngine?
    var nearbyMacs: NearbyMacs<Reply>?
    let sendQUIC: QUICSender
    let sendDualWSS: DualWSSSender

    func search(_ routes: [TransportRoute], for attempt: ShortRequestAttempt) async -> ShortRequestSearch {
        let isOnlyAddress = nearbyMacs == nil && (addressCheck == nil || routes.count < 2)
        guard !isOnlyAddress, !Task.isCancelled, await attempt.canSendFrame() else {
            return ShortRequestSearch(addresses: routes.map(ShortRequestAddress.saved))
        }
        var places: [TransportRoute?] = routes
        if nearbyMacs != nil {
            places.insert(nil, at: routes.lastIndex(where: \.isLocalNetwork).map { $0 + 1 } ?? 0)
        }
        let found = Mutex<DiscoveredLocalHost?>(nil)
        let answers = await OrderedRouteProbe.answers(
            of: places.map { $0 ?? .localNetwork(host: "nearby", port: 0) },
            limit: .seconds(attempt.timeoutSeconds)
        ) { [places] index in
            if let route = places[index] {
                return await ask(attempt, on: route)
            }
            guard let mac = await nearbyMacs?.firstAnswer(to: attempt) else {
                return .unreachable(.timedOut)
            }
            found.withLock { $0 = mac }
            return .reachable(latencyMs: 0)
        }
        let mac = found.withLock(\.self)
        return ShortRequestSearch(
            addresses: answers.indices.compactMap { index in
                places[index].map(ShortRequestAddress.saved) ?? mac.map(ShortRequestAddress.nearby)
            },
            failures: answers.failures
        )
    }

    private func ask(_ attempt: ShortRequestAttempt, on route: TransportRoute) async -> RouteDiagnosticStatus {
        guard let addressCheck else {
            return .reachable(latencyMs: 0)
        }
        return await addressCheck.diagnoseRoute(
            route,
            hostPublicKey: attempt.hostPublicKey,
            timeoutSeconds: attempt.timeoutSeconds
        ).status
    }

    func send(_ attempt: ShortRequestAttempt, to address: ShortRequestAddress) async -> Outcome {
        switch address {
        case let .saved(route):
            return await send(attempt, on: route)
        case let .nearby(mac):
            guard let nearbyMacs else {
                return .failure(.unresolvedHost(mac.serviceName))
            }
            do throws(NetworkAdapterError) {
                return try await .success((nearbyMacs.send(attempt, mac), mac.route))
            } catch {
                return .failure(.network(error.heard(over: mac.route)))
            }
        }
    }

    private func send(_ attempt: ShortRequestAttempt, on route: TransportRoute) async -> Outcome {
        let deadline = ContinuousClock.now + .seconds(attempt.timeoutSeconds)
        switch route {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            return await sendOnCloudflareRoute(route, attempt: attempt)
        case let .tailnet(tailnetRoute):
            let path: QuicDialEndpoint?
            do {
                path = try await runWithDeadline(deadline) { await tailnetDialEndpoint(tailnetRoute) }
            } catch {
                return .failure(error == .requestTimedOut ? .timedOut : .cancelled)
            }
            guard let endpoint = path else {
                return .failure(.noTailnetEndpoint)
            }
            return await sendOnQUICRoute(route, endpoint: endpoint, attempt: attempt, deadline: deadline)
        case let .localNetwork(host, port):
            let endpoint = QuicDialEndpoint(host: host, port: port)
            return await sendOnQUICRoute(route, endpoint: endpoint, attempt: attempt, deadline: deadline)
        }
    }

    private func sendOnQUICRoute(
        _ route: TransportRoute,
        endpoint: QuicDialEndpoint,
        attempt: ShortRequestAttempt,
        deadline: ContinuousClock.Instant
    ) async -> Outcome {
        let resolvedIPs: [String]
        do {
            resolvedIPs = try await TailscaleAddressClassifier.resolveIPAddresses(
                forHost: endpoint.host,
                deadline: deadline,
                using: hostAddressResolver
            )
        } catch {
            return .failure(.network(error))
        }
        guard let target = TailscaleAddressClassifier.resolveDialTarget(
            for: route,
            port: endpoint.port,
            resolvedIPs: resolvedIPs
        ) else {
            return .failure(.unresolvedHost(endpoint.host))
        }
        return await dial(target, attempt: attempt, deadline: deadline)
    }

    private func dial(
        _ target: ResolvedDialTarget,
        attempt: ShortRequestAttempt,
        deadline: ContinuousClock.Instant
    ) async -> Outcome {
        var lastOutcome = Outcome.failure(.timedOut)
        for (index, address) in target.dialHosts.enumerated() {
            guard !Task.isCancelled, await attempt.canSendFrame() else {
                return .failure(.cancelled)
            }
            let left = (deadline - .now) / .seconds(1)
            guard left > 0 else {
                return .failure(.timedOut)
            }
            let addressAttempt = attempt.limited(to: left / Double(target.dialHosts.count - index))
            do throws(NetworkAdapterError) {
                let reply = try await sendQUIC(addressAttempt, address, target.port)
                return .success((reply, target.effectiveRoute))
            } catch {
                lastOutcome = .failure(.network(error.heard(over: target.effectiveRoute)))
                if !error.isAddressReachabilityFailure {
                    return lastOutcome
                }
            }
        }
        return lastOutcome
    }

    private func sendOnCloudflareRoute(_ route: TransportRoute, attempt: ShortRequestAttempt) async -> Outcome {
        guard !Task.isCancelled, await attempt.canSendFrame() else {
            return .failure(.cancelled)
        }
        let auth = await cloudflareAuthProvider(route)
        guard !Task.isCancelled, await attempt.canSendFrame() else {
            return .failure(.cancelled)
        }
        do throws(NetworkAdapterError) {
            return try await .success((sendDualWSS(attempt, route, auth), route))
        } catch {
            return .failure(.network(error))
        }
    }
}
