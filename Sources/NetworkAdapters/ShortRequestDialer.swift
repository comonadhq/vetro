import CryptoNoise
import Foundation
import TransportCore

struct ShortRequestAttempt: Sendable {
    let hostPublicKey: NoisePublicKey
    let timeoutSeconds: TimeInterval
    let canSendFrame: @Sendable () async -> Bool
}

enum ShortRequestFailure: Error, Equatable, Sendable {
    case cancelled
    case timedOut
    case noTailnetEndpoint
    case unresolvedHost(String)
    case network(NetworkAdapterError)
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
    let sendQUIC: QUICSender
    let sendDualWSS: DualWSSSender

    func answers(of routes: [TransportRoute], to attempt: ShortRequestAttempt) async -> AnsweringAddresses {
        guard addressCheck != nil, routes.count > 1, !Task.isCancelled, await attempt.canSendFrame() else {
            return AnsweringAddresses(indices: Array(routes.indices), failures: [])
        }
        return await OrderedRouteProbe.answers(of: routes, limit: .seconds(attempt.timeoutSeconds)) { index in
            await ask(attempt, on: routes[index])
        }
    }

    func ask(_ attempt: ShortRequestAttempt, on route: TransportRoute) async -> RouteDiagnosticStatus {
        guard let addressCheck else {
            return .reachable(latencyMs: 0)
        }
        return await addressCheck.diagnoseRoute(
            route,
            hostPublicKey: attempt.hostPublicKey,
            timeoutSeconds: attempt.timeoutSeconds
        ).status
    }

    func send(_ attempt: ShortRequestAttempt, on route: TransportRoute) async -> Outcome {
        let deadline = ContinuousClock.now + .seconds(attempt.timeoutSeconds)
        switch route {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            return await sendOnCloudflareRoute(route, attempt: attempt)
        case let .tailnet(tailnetRoute):
            guard let endpoint = await tailnetDialEndpoint(tailnetRoute) else {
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
        for address in target.dialHosts {
            guard !Task.isCancelled, await attempt.canSendFrame() else {
                return .failure(.cancelled)
            }
            let left = deadline - ContinuousClock.now
            guard left > .zero else {
                return .failure(.timedOut)
            }
            let addressAttempt = ShortRequestAttempt(
                hostPublicKey: attempt.hostPublicKey,
                timeoutSeconds: left / .seconds(1),
                canSendFrame: attempt.canSendFrame
            )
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
