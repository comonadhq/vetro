import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

public struct ShortPowerActionRequestContext: Sendable {
    public let action: PowerActionKind
    public let requestID: UUID
    public let hostPublicKey: NoisePublicKey
    public let timeoutSeconds: TimeInterval
    public let canSendPowerFrame: @Sendable () async -> Bool

    public init(
        action: PowerActionKind,
        requestID: UUID,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval,
        canSendPowerFrame: @escaping @Sendable () async -> Bool = { true }
    ) {
        self.action = action
        self.requestID = requestID
        self.hostPublicKey = hostPublicKey
        self.timeoutSeconds = timeoutSeconds
        self.canSendPowerFrame = canSendPowerFrame
    }
}

func requirePowerPermission(
    _ canSendPowerFrame: @Sendable () async -> Bool
) async throws(NetworkAdapterError) {
    guard !Task.isCancelled, await canSendPowerFrame(), !Task.isCancelled else {
        throw .powerActionCancelledByCaller
    }
}

public enum ShortPowerActionOutcome: Equatable, Sendable {
    case completed(result: PowerActionResult, route: TransportRoute)
    case cancelled
    case replyUncertain
    case authFailed(RouteAuthFailureReason)
    case hostUnsupported
    case protocolVersionMismatch(UInt16)
    case peerDeniedByHost(detail: String)
    case unreachable(RouteUnreachableReason)

    var failurePriority: Int {
        switch self {
        case .completed:
            100
        case .cancelled:
            98
        case .replyUncertain:
            95
        case .hostUnsupported, .protocolVersionMismatch:
            90
        case .authFailed(.hostIdentityMismatch):
            15
        case .authFailed:
            80
        case .peerDeniedByHost:
            70
        case let .unreachable(reason):
            reason.isSilenceOfTheHost ? 10 : 20
        }
    }

    var stopsRouteSearch: Bool {
        switch self {
        case .completed, .cancelled, .replyUncertain, .hostUnsupported, .protocolVersionMismatch:
            true
        case .authFailed(.hostRejectedClientKey):
            true
        case .authFailed, .peerDeniedByHost, .unreachable:
            false
        }
    }
}

public struct ShortPowerActionClient: Sendable {
    public typealias HostAddressResolver = ConnectionCheckEngine.HostAddressResolver
    public typealias CloudflareAuthProvider = ConnectionCheckEngine.CloudflareAuthProvider
    public typealias QUICPowerActionSender = @Sendable (
        ShortPowerActionRequestContext,
        String,
        UInt16
    ) async throws(NetworkAdapterError) -> PowerActionResult
    public typealias DualWSSPowerActionSender = @Sendable (
        ShortPowerActionRequestContext,
        TransportRoute,
        CloudflareTunnelAuth
    ) async throws(NetworkAdapterError) -> PowerActionResult

    fileprivate struct RouteAttemptContext: Sendable {
        let action: PowerActionKind
        let requestID: UUID
        let hostPublicKey: NoisePublicKey
        let timeoutSeconds: TimeInterval
        let canSendPowerFrame: @Sendable () async -> Bool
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
        sendQUIC = { request, host, port throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: clientStaticKey)
            return try await transport.sendPowerAction(
                request.action,
                requestID: request.requestID,
                host: host,
                port: port,
                hostPublicKey: request.hostPublicKey,
                timeoutSeconds: request.timeoutSeconds,
                canSendPowerFrame: request.canSendPowerFrame
            )
        }
        sendDualWSS = { request, route, auth throws(NetworkAdapterError) in
            let endpoint = try DualWebSocketEndpoint(route: route, auth: auth)
            let transport = ClientDualWebSocketTransport(clientStaticKey: clientStaticKey)
            return try await transport.sendPowerAction(
                request.action,
                requestID: request.requestID,
                endpoint: endpoint,
                hostPublicKey: request.hostPublicKey,
                timeoutSeconds: request.timeoutSeconds,
                canSendPowerFrame: request.canSendPowerFrame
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
        timeoutSeconds: TimeInterval = 5.0,
        canSendPowerFrame: @escaping @Sendable () async -> Bool = { true }
    ) async -> ShortPowerActionOutcome {
        let context = RouteAttemptContext(
            action: action,
            requestID: requestID,
            hostPublicKey: hostPublicKey,
            timeoutSeconds: max(0.05, timeoutSeconds),
            canSendPowerFrame: canSendPowerFrame
        )
        var bestFailure: ShortPowerActionOutcome?

        for route in routes {
            guard !Task.isCancelled, await context.canSendPowerFrame() else {
                return .cancelled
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
            guard !Task.isCancelled, await context.canSendPowerFrame() else {
                return .cancelled
            }
            let remaining = Self.remainingSeconds(until: deadline)
            guard remaining > 0 else {
                return .unreachable(.timedOut)
            }
            let request = ShortPowerActionRequestContext(
                action: context.action,
                requestID: context.requestID,
                hostPublicKey: context.hostPublicKey,
                timeoutSeconds: remaining,
                canSendPowerFrame: context.canSendPowerFrame
            )
            do throws(NetworkAdapterError) {
                let result = try await sendQUIC(request, address, target.port)
                return .completed(result: result, route: target.effectiveRoute)
            } catch {
                let mapped = mapError(error.heard(over: target.effectiveRoute))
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
        guard !Task.isCancelled, await context.canSendPowerFrame() else {
            return .cancelled
        }
        let auth = await cloudflareAuthProvider(route)
        guard !Task.isCancelled, await context.canSendPowerFrame() else {
            return .cancelled
        }
        let request = ShortPowerActionRequestContext(
            action: context.action,
            requestID: context.requestID,
            hostPublicKey: context.hostPublicKey,
            timeoutSeconds: context.timeoutSeconds,
            canSendPowerFrame: context.canSendPowerFrame
        )
        do throws(NetworkAdapterError) {
            let result = try await sendDualWSS(request, route, auth)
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
        case .powerActionCancelledByCaller:
            return .cancelled
        case .powerActionReplyUncertain:
            return .replyUncertain
        case .hostDoesNotSupportQuickPower:
            return .hostUnsupported
        case let .protocolViolation(.unsupportedProtocolVersion(version)):
            return .protocolVersionMismatch(version)
        case .unauthorizedPeer, .noise:
            return .authFailed(error == .unauthorizedPeer ? .hostRejectedClientKey : .hostIdentityMismatch)
        case let .tailscalePeerDenied(reason):
            return .peerDeniedByHost(detail: reason)
        default:
            return .unreachable(unreachableReason(of: error))
        }
    }

    func unreachableReason(of error: NetworkAdapterError) -> RouteUnreachableReason {
        switch error {
        case let .tailscaleLocalAPIUnavailable(reason):
            .tailscaleLocalAPIUnavailable(detail: reason)
        case .peerPersistenceFailed:
            .pairedDevicesUnreadable
        case .requestTimedOut:
            .timedOut
        case let .connectionFailed(reason):
            .connectionFailed(detail: reason)
        case .connectionClosed:
            .connectionClosedBeforeHandshake
        default:
            .transportError(detail: "\(error)")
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
