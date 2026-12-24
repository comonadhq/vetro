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

    init?(failed status: RouteDiagnosticStatus) {
        switch status {
        case .reachable: return nil
        case let .authFailed(reason): self = .authFailed(reason)
        case let .peerDeniedByHost(detail): self = .peerDeniedByHost(detail: detail)
        case let .unreachable(reason): self = .unreachable(reason)
        }
    }

    var stopsRouteSearch: Bool {
        switch self {
        case .completed, .cancelled, .replyUncertain, .hostUnsupported, .protocolVersionMismatch:
            true
        case .authFailed(.hostRejectedClientKey), .unreachable(.pairedDevicesUnreadable):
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

    private let sendQUIC: QUICPowerActionSender
    private let sendDualWSS: DualWSSPowerActionSender
    private let hostAddressResolver: HostAddressResolver
    private let tailnetDialEndpoint: TailnetDialEndpointResolver
    private let cloudflareAuthProvider: CloudflareAuthProvider
    private let addressCheck: ConnectionCheckEngine?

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
        addressCheck = ConnectionCheckEngine(
            clientStaticKey: clientStaticKey,
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: tailnetDialEndpoint,
            cloudflareAuthProvider: cloudflareAuthProvider
        )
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
        addressCheck: ConnectionCheckEngine? = nil,
        sendQUIC: @escaping QUICPowerActionSender,
        sendDualWSS: @escaping DualWSSPowerActionSender
    ) {
        self.hostAddressResolver = hostAddressResolver
        self.tailnetDialEndpoint = tailnetDialEndpoint
        self.cloudflareAuthProvider = cloudflareAuthProvider
        self.addressCheck = addressCheck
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
        let dialer = makeDialer(for: action, requestID: requestID)
        let attempt = ShortRequestAttempt(
            hostPublicKey: hostPublicKey,
            timeoutSeconds: max(0.05, timeoutSeconds),
            canSendFrame: canSendPowerFrame
        )
        let answers = await dialer.answers(of: routes, to: attempt)
        var failures = answers.failures.compactMap(ShortPowerActionOutcome.init(failed:))

        for index in answers.indices {
            guard !Task.isCancelled, await canSendPowerFrame() else {
                return .cancelled
            }
            let outcome = await powerOutcome(of: dialer.send(attempt, on: routes[index]))
            if outcome.stopsRouteSearch {
                return outcome
            }
            failures.append(outcome)
        }
        return failures.reduce(nil) { best, next in
            best.map { next.failurePriority > $0.failurePriority ? next : $0 } ?? next
        } ?? .unreachable(.connectionFailed(detail: "No configured route"))
    }

    private func makeDialer(for action: PowerActionKind, requestID: UUID) -> ShortRequestDialer<PowerActionResult> {
        let context: @Sendable (ShortRequestAttempt) -> ShortPowerActionRequestContext = { attempt in
            ShortPowerActionRequestContext(
                action: action,
                requestID: requestID,
                hostPublicKey: attempt.hostPublicKey,
                timeoutSeconds: attempt.timeoutSeconds,
                canSendPowerFrame: attempt.canSendFrame
            )
        }
        return ShortRequestDialer(
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: tailnetDialEndpoint,
            cloudflareAuthProvider: cloudflareAuthProvider,
            addressCheck: addressCheck,
            sendQUIC: { [sendQUIC] attempt, host, port throws(NetworkAdapterError) in
                try await sendQUIC(context(attempt), host, port)
            },
            sendDualWSS: { [sendDualWSS] attempt, route, auth throws(NetworkAdapterError) in
                try await sendDualWSS(context(attempt), route, auth)
            }
        )
    }

    private func powerOutcome(of outcome: ShortRequestDialer<PowerActionResult>.Outcome) -> ShortPowerActionOutcome {
        switch outcome {
        case let .success((result, route)): .completed(result: result, route: route)
        case .failure(.cancelled): .cancelled
        case .failure(.timedOut): .unreachable(.timedOut)
        case .failure(.noTailnetEndpoint): .unreachable(.tailnetNodeNotRunning)
        case let .failure(.unresolvedHost(host)): .unreachable(.hostResolutionFailed(host: host))
        case let .failure(.network(error)): mapError(error)
        }
    }

    private func mapError(_ error: NetworkAdapterError) -> ShortPowerActionOutcome {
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

    private func mapCloudflareError(_ error: NetworkAdapterError) -> ShortPowerActionOutcome? {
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
}
