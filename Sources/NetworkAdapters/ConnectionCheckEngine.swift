import CryptoNoise
import Foundation
import TransportCore

public enum RouteAuthFailureReason: Equatable, Sendable {
    case hostRejectedClientKey
    case hostIdentityMismatch
    case cloudflareAccessSignInRequired
    case cloudflareAccessDenied
    case quickTunnelApprovalDenied
}

public enum RouteUnreachableReason: Equatable, Sendable {
    case tailnetNodeNotRunning
    case hostResolutionFailed(host: String)
    case timedOut
    case dualWSSProberNotConfigured
    case tailscaleLocalAPIUnavailable(detail: String)
    case hostBusy
    case pairedDevicesUnreadable
    case differentAppVersion
    case connectionFailed(detail: String)
    case connectionClosedBeforeHandshake
    case cloudflareJWKSUnavailable(detail: String)
    case quickTunnelDisabled
    case quickTunnelExpired
    case dualWSSMediaLaneFailed(detail: String)
    case cloudflaredUnavailable(detail: String)
    case transportError(detail: String)
}

public extension RouteUnreachableReason {
    var isSilenceOfTheHost: Bool {
        switch self {
        case .tailnetNodeNotRunning, .tailscaleLocalAPIUnavailable, .cloudflareJWKSUnavailable, .quickTunnelDisabled,
             .quickTunnelExpired, .pairedDevicesUnreadable:
            false
        case .hostResolutionFailed, .timedOut, .dualWSSProberNotConfigured, .hostBusy, .differentAppVersion,
             .connectionFailed, .connectionClosedBeforeHandshake, .dualWSSMediaLaneFailed, .cloudflaredUnavailable,
             .transportError:
            true
        }
    }
}

public enum RouteDiagnosticStatus: Equatable, Sendable {
    case reachable(latencyMs: Int)
    case authFailed(RouteAuthFailureReason)
    case peerDeniedByHost(detail: String)
    case unreachable(RouteUnreachableReason)

    var isAnswerOfTheMac: Bool {
        switch self {
        case .reachable, .authFailed(.hostRejectedClientKey), .unreachable(.differentAppVersion),
             .unreachable(.pairedDevicesUnreadable):
            true
        case .authFailed, .peerDeniedByHost, .unreachable:
            false
        }
    }

    public var isReachable: Bool {
        if case .reachable = self {
            return true
        }
        return false
    }
}

public struct RouteDiagnosticResult: Equatable, Identifiable, Sendable {
    public var id: String {
        route.canonicalString
    }

    public let route: TransportRoute
    public let status: RouteDiagnosticStatus

    public init(route: TransportRoute, status: RouteDiagnosticStatus) {
        self.route = route
        self.status = status
    }
}

public struct ConnectionCheckEngine: Sendable {
    public typealias HostAddressResolver = @Sendable (String) async -> [String]
    public typealias CloudflareAuthProvider = @Sendable (TransportRoute) async -> CloudflareTunnelAuth
    public typealias QUICRouteProber = @Sendable (
        String,
        UInt16,
        NoisePublicKey,
        TimeInterval
    ) async throws(NetworkAdapterError) -> Int
    public typealias DualWSSRouteProber = @Sendable (
        TransportRoute,
        CloudflareTunnelAuth,
        NoisePublicKey,
        TimeInterval
    ) async throws(NetworkAdapterError) -> Int

    private let probeQUIC: QUICRouteProber
    private let probeDualWSS: DualWSSRouteProber?
    private let hostAddressResolver: HostAddressResolver
    private let tailnetDialEndpoint: TailnetDialEndpointResolver
    private let cloudflareAuthProvider: CloudflareAuthProvider
    var maxStagger: TimeInterval = 0.25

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
        probeQUIC = { host, port, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: clientStaticKey)
            let result = try await transport.probe(
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            return result.latencyMs
        }
        probeDualWSS = { route, auth, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let endpoint = try DualWebSocketEndpoint(route: route, auth: auth)
            let transport = ClientDualWebSocketTransport(clientStaticKey: clientStaticKey)
            let result = try await transport.probe(
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            return result.latencyMs
        }
    }

    public init(
        hostAddressResolver: @escaping HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver = { QuicDialEndpoint.vetroRelay(of: $0) },
        cloudflareAuthProvider: @escaping CloudflareAuthProvider = { _ in .none },
        probeQUIC: @escaping QUICRouteProber,
        probeDualWSS: DualWSSRouteProber? = nil
    ) {
        self.hostAddressResolver = hostAddressResolver
        self.tailnetDialEndpoint = tailnetDialEndpoint
        self.cloudflareAuthProvider = cloudflareAuthProvider
        self.probeQUIC = probeQUIC
        self.probeDualWSS = probeDualWSS
    }

    public func diagnoseRoutes(
        _ routes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> [RouteDiagnosticResult] {
        var results: [RouteDiagnosticResult] = []
        results.reserveCapacity(routes.count)
        for route in routes {
            if Task.isCancelled {
                break
            }
            let result = await diagnoseRoute(
                route,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            results.append(result)
        }
        return results
    }

    public func diagnoseRoute(
        _ route: TransportRoute,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> RouteDiagnosticResult {
        let clampedTimeout = max(0.05, timeoutSeconds)
        let deadline = ContinuousClock.now + .seconds(clampedTimeout)
        switch route {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            return await evaluateCloudflareRoute(
                route,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: clampedTimeout
            )
        case let .tailnet(tailnetRoute):
            let path: QuicDialEndpoint?
            do {
                path = try await runWithDeadline(deadline) { [tailnetDialEndpoint] in
                    await tailnetDialEndpoint(tailnetRoute)
                }
            } catch {
                return RouteDiagnosticResult(route: route, status: Self.routeStatus(of: error))
            }
            guard let endpoint = path else {
                return RouteDiagnosticResult(
                    route: route,
                    status: .unreachable(.tailnetNodeNotRunning)
                )
            }
            return await resolveAndProbeRoute(
                route,
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                deadline: deadline
            )
        case let .localNetwork(host, port):
            return await resolveAndProbeRoute(
                route,
                endpoint: QuicDialEndpoint(host: host, port: port),
                hostPublicKey: hostPublicKey,
                deadline: deadline
            )
        }
    }
}

private extension ConnectionCheckEngine {
    func resolveAndProbeRoute(
        _ route: TransportRoute,
        endpoint: QuicDialEndpoint,
        hostPublicKey: NoisePublicKey,
        deadline: ContinuousClock.Instant
    ) async -> RouteDiagnosticResult {
        let resolvedIPs: [String]
        do {
            resolvedIPs = try await TailscaleAddressClassifier.resolveIPAddresses(
                forHost: endpoint.host,
                deadline: deadline,
                using: hostAddressResolver
            )
        } catch {
            return RouteDiagnosticResult(route: route, status: Self.routeStatus(of: error))
        }
        guard let target = TailscaleAddressClassifier.resolveDialTarget(
            for: route,
            port: endpoint.port,
            resolvedIPs: resolvedIPs
        ) else {
            return RouteDiagnosticResult(
                route: route,
                status: .unreachable(.hostResolutionFailed(host: endpoint.host))
            )
        }
        let status = await probeResolvedTarget(
            target,
            hostPublicKey: hostPublicKey,
            deadline: deadline
        )
        return RouteDiagnosticResult(route: target.effectiveRoute, status: status)
    }

    func probeResolvedTarget(
        _ target: ResolvedDialTarget,
        hostPublicKey: NoisePublicKey,
        deadline: ContinuousClock.Instant
    ) async -> RouteDiagnosticStatus {
        guard Self.remainingSeconds(until: deadline) > 0 else {
            return .unreachable(.timedOut)
        }
        let probeQUIC = probeQUIC
        let prober: QUICRouteProber = { host, port, key, seconds throws(NetworkAdapterError) in
            do throws(NetworkAdapterError) {
                return try await probeQUIC(host, port, key, seconds)
            } catch {
                throw error.heard(over: target.effectiveRoute)
            }
        }
        let engine = self
        do {
            return try await runWithDeadline(deadline) {
                var runner = StaggeredProbeRunner(
                    target: target,
                    hostPublicKey: hostPublicKey,
                    deadline: deadline,
                    maxStagger: engine.maxStagger,
                    probeAttempt: { host, port, key, timeout in
                        await engine.runSingleProbeAttempt(
                            prober: prober,
                            host: host,
                            port: port,
                            hostPublicKey: key,
                            timeoutSeconds: timeout
                        )
                    }
                )
                return await runner.run()
            }
        } catch {
            return Self.routeStatus(of: error)
        }
    }

    func runSingleProbeAttempt(
        prober: QUICRouteProber,
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async -> ProbeAttemptOutcome {
        do {
            let latencyMs = try await prober(host, port, hostPublicKey, timeoutSeconds)
            return ProbeAttemptOutcome(status: .reachable(latencyMs: max(0, latencyMs)), settlesRoute: true)
        } catch {
            return ProbeAttemptOutcome(
                status: Self.routeStatus(of: error),
                settlesRoute: !error.isAddressReachabilityFailure
            )
        }
    }

    func evaluateCloudflareRoute(
        _ route: TransportRoute,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async -> RouteDiagnosticResult {
        guard let probeDualWSS else {
            return RouteDiagnosticResult(
                route: route,
                status: .unreachable(.dualWSSProberNotConfigured)
            )
        }
        let auth = await cloudflareAuthProvider(route)
        do throws(NetworkAdapterError) {
            let latencyMs = try await probeDualWSS(route, auth, hostPublicKey, timeoutSeconds)
            return RouteDiagnosticResult(
                route: route,
                status: .reachable(latencyMs: max(0, latencyMs))
            )
        } catch {
            return RouteDiagnosticResult(
                route: route,
                status: Self.routeStatus(of: error)
            )
        }
    }

    static func remainingSeconds(until deadline: ContinuousClock.Instant) -> TimeInterval {
        let diff = deadline - ContinuousClock.now
        return Double(diff.components.seconds)
            + Double(diff.components.attoseconds) / 1_000_000_000_000_000_000.0
    }

    static func routeStatus(of error: NetworkAdapterError) -> RouteDiagnosticStatus {
        if let tunnelStatus = cloudflareStatus(of: error) {
            return tunnelStatus
        }
        switch error {
        case let .tailscalePeerDenied(reason):
            return .peerDeniedByHost(detail: reason)
        case let .tailscaleLocalAPIUnavailable(reason):
            return .unreachable(.tailscaleLocalAPIUnavailable(detail: reason))
        case .unauthorizedPeer:
            return .authFailed(.hostRejectedClientKey)
        case .noise:
            return .authFailed(.hostIdentityMismatch)
        case .protocolViolation(.unsupportedProtocolVersion):
            return .unreachable(.differentAppVersion)
        case .hostBusy:
            return .unreachable(.hostBusy)
        case .peerPersistenceFailed:
            return .unreachable(.pairedDevicesUnreadable)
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

    static func cloudflareStatus(of error: NetworkAdapterError) -> RouteDiagnosticStatus? {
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
        case .quickTunnelApprovalDenied:
            .authFailed(.quickTunnelApprovalDenied)
        case let .dualWebSocketMediaBindFailed(reason):
            .unreachable(.dualWSSMediaLaneFailed(detail: reason))
        case let .cloudflaredUnavailable(reason):
            .unreachable(.cloudflaredUnavailable(detail: reason))
        default:
            nil
        }
    }
}

public extension ConnectionCheckEngine {
    static func status(of error: NetworkAdapterError) -> RouteDiagnosticStatus {
        routeStatus(of: error)
    }
}
