import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

public enum ShortPowerActionOutcome: Equatable, Sendable {
    case completed(result: PowerActionResult, route: TransportRoute)
    case replyUncertain
    case tierRestricted(RouteDenial)
    case authFailed(RouteAuthFailureReason)
    case hostUnsupported
    case protocolVersionMismatch(UInt16)
    case peerDeniedByHost(detail: String)
    case unreachable(RouteUnreachableReason)

    var failurePriority: Int {
        switch self {
        case .completed:
            100
        case .replyUncertain:
            95
        case .hostUnsupported, .protocolVersionMismatch:
            90
        case .authFailed:
            80
        case .peerDeniedByHost:
            70
        case .tierRestricted:
            60
        case .unreachable:
            10
        }
    }

    var stopsRouteSearch: Bool {
        switch self {
        case .completed, .replyUncertain, .hostUnsupported, .protocolVersionMismatch:
            true
        case .authFailed(.hostRejectedClientKey):
            true
        case .authFailed, .peerDeniedByHost, .tierRestricted, .unreachable:
            false
        }
    }
}

public struct ShortPowerActionClient: Sendable {
    public typealias HostAddressResolver = ConnectionCheckEngine.HostAddressResolver
    public typealias CloudflareAuthProvider = ConnectionCheckEngine.CloudflareAuthProvider
    public typealias QUICPowerActionSender = @Sendable (
        PowerActionKind,
        UUID,
        String,
        UInt16,
        NoisePublicKey,
        TimeInterval
    ) async throws(NetworkAdapterError) -> PowerActionResult
    public typealias DualWSSPowerActionSender = @Sendable (
        PowerActionKind,
        UUID,
        TransportRoute,
        CloudflareTunnelAuth,
        NoisePublicKey,
        TimeInterval
    ) async throws(NetworkAdapterError) -> PowerActionResult

    fileprivate struct RouteAttemptContext: Sendable {
        let action: PowerActionKind
        let requestID: UUID
        let hostPublicKey: NoisePublicKey
        let hostAllowance: @Sendable () async -> HostAllowance
        let timeoutSeconds: TimeInterval
    }

    private let sendQUIC: QUICPowerActionSender
    private let sendDualWSS: DualWSSPowerActionSender
    private let hostAddressResolver: HostAddressResolver
    private let tailnetDialEndpoint: TailnetDialEndpointResolver
    private let cloudflareAuthProvider: CloudflareAuthProvider

    public init(
        clientStaticKey: NoisePrivateKey,
        hostAddressResolver: @escaping HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver = { QuicDialEndpoint.vetroRelay(of: $0) },
        cloudflareAuthProvider: @escaping CloudflareAuthProvider = { _ in .none }
    ) {
        self.hostAddressResolver = hostAddressResolver
        self.tailnetDialEndpoint = tailnetDialEndpoint
        self.cloudflareAuthProvider = cloudflareAuthProvider
        sendQUIC = { action, requestID, host, port, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: clientStaticKey)
            return try await transport.sendPowerAction(
                action,
                requestID: requestID,
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
        }
        sendDualWSS = { action, requestID, route, auth, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let endpoint = try DualWebSocketEndpoint(route: route, auth: auth)
            let transport = ClientDualWebSocketTransport(clientStaticKey: clientStaticKey)
            return try await transport.sendPowerAction(
                action,
                requestID: requestID,
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
        }
    }

    public init(
        hostAddressResolver: @escaping HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver = { QuicDialEndpoint.vetroRelay(of: $0) },
        cloudflareAuthProvider: @escaping CloudflareAuthProvider = { _ in .none },
        sendQUIC: @escaping QUICPowerActionSender,
        sendDualWSS: @escaping DualWSSPowerActionSender
    ) {
        self.hostAddressResolver = hostAddressResolver
        self.tailnetDialEndpoint = tailnetDialEndpoint
        self.cloudflareAuthProvider = cloudflareAuthProvider
        self.sendQUIC = sendQUIC
        self.sendDualWSS = sendDualWSS
    }

    public func sendPowerAction(
        _ action: PowerActionKind,
        requestID: UUID = UUID(),
        routes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        hostAllowance: HostAllowance,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> ShortPowerActionOutcome {
        await sendPowerAction(
            action,
            requestID: requestID,
            routes: routes,
            hostPublicKey: hostPublicKey,
            hostAllowance: { hostAllowance },
            timeoutSeconds: timeoutSeconds
        )
    }

    public func sendPowerAction(
        _ action: PowerActionKind,
        requestID: UUID = UUID(),
        routes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        hostAllowance: @escaping @Sendable () async -> HostAllowance,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> ShortPowerActionOutcome {
        let context = RouteAttemptContext(
            action: action,
            requestID: requestID,
            hostPublicKey: hostPublicKey,
            hostAllowance: hostAllowance,
            timeoutSeconds: max(0.05, timeoutSeconds)
        )
        var bestFailure: ShortPowerActionOutcome?

        for route in routes {
            if Task.isCancelled {
                return .unreachable(.connectionClosedBeforeHandshake)
            }
            let outcome = await sendOnRoute(route, context: context)
            if outcome.stopsRouteSearch {
                return outcome
            }
            if let currentBest = bestFailure {
                if outcome.failurePriority > currentBest.failurePriority {
                    bestFailure = outcome
                }
            } else {
                bestFailure = outcome
            }
        }
        return bestFailure ?? .unreachable(.connectionFailed(detail: "No configured route"))
    }
}

private extension ShortPowerActionClient {
    func sendOnRoute(
        _ route: TransportRoute,
        context: RouteAttemptContext
    ) async -> ShortPowerActionOutcome {
        let deadline = ContinuousClock.now + .seconds(context.timeoutSeconds)
        switch route {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            return await sendOnCloudflareRoute(route, context: context)
        case let .tailnet(tailnetRoute):
            if case let .needsPersonal(denial) = await routeAccess(route, for: context.hostAllowance()) {
                return .tierRestricted(denial)
            }
            guard let endpoint = await tailnetDialEndpoint(tailnetRoute) else {
                return .unreachable(.tailnetNodeNotRunning)
            }
            return await sendOnQUICRoute(route, endpoint: endpoint, context: context, deadline: deadline)
        case let .localNetwork(host, port):
            return await sendOnQUICRoute(
                route,
                endpoint: QuicDialEndpoint(host: host, port: port),
                context: context,
                deadline: deadline
            )
        }
    }

    func sendOnQUICRoute(
        _ route: TransportRoute,
        endpoint: QuicDialEndpoint,
        context: RouteAttemptContext,
        deadline: ContinuousClock.Instant
    ) async -> ShortPowerActionOutcome {
        let resolvedIPs: [String]
        do {
            resolvedIPs = try await TailscaleAddressClassifier.resolveIPAddresses(
                forHost: endpoint.host,
                deadline: deadline,
                using: hostAddressResolver
            )
        } catch {
            return mapError(error)
        }
        if case let .needsPersonal(denial) = await routeAccess(route, for: context.hostAllowance()) {
            return .tierRestricted(denial)
        }
        guard let target = TailscaleAddressClassifier.resolveDialTarget(
            for: route,
            port: endpoint.port,
            resolvedIPs: resolvedIPs
        ) else {
            return .unreachable(.hostResolutionFailed(host: endpoint.host))
        }
        return await dialResolvedTarget(target, context: context, deadline: deadline)
    }

    func dialResolvedTarget(
        _ target: ResolvedDialTarget,
        context: RouteAttemptContext,
        deadline: ContinuousClock.Instant
    ) async -> ShortPowerActionOutcome {
        var lastOutcome: ShortPowerActionOutcome = .unreachable(.timedOut)
        for address in target.dialHosts {
            if Task.isCancelled {
                return .unreachable(.connectionClosedBeforeHandshake)
            }
            let remaining = Self.remainingSeconds(until: deadline)
            guard remaining > 0 else {
                return .unreachable(.timedOut)
            }
            if case let .needsPersonal(denial) = await routeAccess(
                target.effectiveRoute,
                for: context.hostAllowance()
            ) {
                return .tierRestricted(denial)
            }
            do throws(NetworkAdapterError) {
                let result = try await sendQUIC(
                    context.action,
                    context.requestID,
                    address,
                    target.port,
                    context.hostPublicKey,
                    remaining
                )
                return .completed(result: result, route: target.effectiveRoute)
            } catch {
                let mapped = mapError(error)
                if !error.isAddressReachabilityFailure {
                    return mapped
                }
                lastOutcome = mapped
            }
        }
        return lastOutcome
    }

    func sendOnCloudflareRoute(
        _ route: TransportRoute,
        context: RouteAttemptContext
    ) async -> ShortPowerActionOutcome {
        if case let .needsPersonal(denial) = await routeAccess(route, for: context.hostAllowance()) {
            return .tierRestricted(denial)
        }
        let auth = await cloudflareAuthProvider(route)
        if case let .needsPersonal(denial) = await routeAccess(route, for: context.hostAllowance()) {
            return .tierRestricted(denial)
        }
        do throws(NetworkAdapterError) {
            let result = try await sendDualWSS(
                context.action,
                context.requestID,
                route,
                auth,
                context.hostPublicKey,
                context.timeoutSeconds
            )
            return .completed(result: result, route: route)
        } catch {
            return mapError(error)
        }
    }

    func mapError(_ error: NetworkAdapterError) -> ShortPowerActionOutcome {
        if let cloudflareOutcome = mapCloudflareError(error) {
            return cloudflareOutcome
        }
        switch error {
        case .powerActionReplyUncertain:
            return .replyUncertain
        case .hostDoesNotSupportQuickPower:
            return .hostUnsupported
        case let .protocolViolation(.unsupportedProtocolVersion(version)):
            return .protocolVersionMismatch(version)
        case .unauthorizedPeer, .noise:
            return .authFailed(.hostRejectedClientKey)
        case let .tailscalePeerDenied(reason):
            return .peerDeniedByHost(detail: reason)
        case let .tailscaleLocalAPIUnavailable(reason):
            return .unreachable(.tailscaleLocalAPIUnavailable(detail: reason))
        case .requestTimedOut:
            return .unreachable(.timedOut)
        case let .connectionFailed(reason):
            return .unreachable(.connectionFailed(detail: reason))
        case .connectionClosed:
            return .unreachable(.connectionClosedBeforeHandshake)
        default:
            return .unreachable(.transportError(detail: "\(error)"))
        }
    }

    func mapCloudflareError(_ error: NetworkAdapterError) -> ShortPowerActionOutcome? {
        switch error {
        case .cloudflareAccessUnauthorized:
            .authFailed(.cloudflareAccessSignInRequired)
        case .cloudflareAccessForbidden:
            .authFailed(.cloudflareAccessDenied)
        case let .cloudflareJWKSUnavailable(reason):
            .unreachable(.cloudflareJWKSUnavailable(detail: reason))
        case .quickTunnelDisabled:
            .unreachable(.quickTunnelDisabled)
        case .quickTunnelExpired:
            .unreachable(.quickTunnelExpired)
        default:
            nil
        }
    }

    static func remainingSeconds(until deadline: ContinuousClock.Instant) -> TimeInterval {
        let diff = deadline - ContinuousClock.now
        return Double(diff.components.seconds)
            + Double(diff.components.attoseconds) / 1_000_000_000_000_000_000.0
    }
}
