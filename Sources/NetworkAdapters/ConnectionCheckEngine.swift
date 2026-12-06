import CryptoNoise
import Foundation
import TransportCore

public enum RouteDiagnosticStatus: Equatable, Sendable {
    case reachable(latencyMs: Int)
    case tierRestricted(reason: String)
    case authFailed(reason: String)
    case peerDeniedByHost(reason: String)
    case unreachable(reason: String)
    case unsupportedInRelease(reason: String)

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
    public let label: String
    public let status: RouteDiagnosticStatus

    public init(route: TransportRoute, label: String, status: RouteDiagnosticStatus) {
        self.route = route
        self.label = label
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
        hostAllowance: HostAllowance,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> [RouteDiagnosticResult] {
        await diagnoseRoutes(
            routes,
            hostPublicKey: hostPublicKey,
            hostAllowance: { hostAllowance },
            timeoutSeconds: timeoutSeconds
        )
    }

    public func diagnoseRoutes(
        _ routes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        hostAllowance: @escaping @Sendable () async -> HostAllowance,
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
                hostAllowance: hostAllowance,
                timeoutSeconds: timeoutSeconds
            )
            results.append(result)
        }
        return results
    }

    public func diagnoseRoute(
        _ route: TransportRoute,
        hostPublicKey: NoisePublicKey,
        hostAllowance: HostAllowance,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> RouteDiagnosticResult {
        await diagnoseRoute(
            route,
            hostPublicKey: hostPublicKey,
            hostAllowance: { hostAllowance },
            timeoutSeconds: timeoutSeconds
        )
    }

    public func diagnoseRoute(
        _ route: TransportRoute,
        hostPublicKey: NoisePublicKey,
        hostAllowance: @escaping @Sendable () async -> HostAllowance,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> RouteDiagnosticResult {
        let clampedTimeout = max(0.05, timeoutSeconds)
        let deadline = ContinuousClock.now + .seconds(clampedTimeout)
        switch route {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            return await evaluateCloudflareRoute(
                route,
                hostPublicKey: hostPublicKey,
                hostAllowance: hostAllowance,
                timeoutSeconds: clampedTimeout
            )
        case let .tailnet(tailnetRoute):
            if case let .needsPersonal(denial) = await routeAccess(route, for: hostAllowance()) {
                return tierRestrictedResult(for: route, denial: denial)
            }
            guard let endpoint = await tailnetDialEndpoint(tailnetRoute) else {
                return RouteDiagnosticResult(
                    route: route,
                    label: Self.label(for: route),
                    status: .unreachable(reason: "The tailnet node of this device is not running.")
                )
            }
            return await resolveAndProbeRoute(
                route,
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                hostAllowance: hostAllowance,
                deadline: deadline
            )
        case let .localNetwork(host, port):
            return await resolveAndProbeRoute(
                route,
                endpoint: QuicDialEndpoint(host: host, port: port),
                hostPublicKey: hostPublicKey,
                hostAllowance: hostAllowance,
                deadline: deadline
            )
        }
    }

    public static func tierRestrictedStatus(for denial: RouteDenial) -> RouteDiagnosticStatus {
        switch denial {
        case .extraHost:
            .tierRestricted(
                reason: "Free includes Tailscale for 1 Mac. Vetro Personal unlocks it for this Mac."
            )
        case .cloudflareTunnel:
            .tierRestricted(
                reason: "Vetro Personal unlocks your own Cloudflare Tunnel. Local network stays available."
            )
        }
    }

    public static func label(for route: TransportRoute) -> String {
        switch route {
        case .localNetwork:
            "Local Network"
        case .tailnet:
            "Tailscale"
        case .cloudflareNamedTunnel:
            "Cloudflare Tunnel"
        case .cloudflareQuickTunnel:
            "Quick Tunnel"
        }
    }
}

private extension ConnectionCheckEngine {
    func resolveAndProbeRoute(
        _ route: TransportRoute,
        endpoint: QuicDialEndpoint,
        hostPublicKey: NoisePublicKey,
        hostAllowance: @escaping @Sendable () async -> HostAllowance,
        deadline: ContinuousClock.Instant
    ) async -> RouteDiagnosticResult {
        let label = Self.label(for: route)
        let resolvedIPs: [String]
        do {
            resolvedIPs = try await TailscaleAddressClassifier.resolveIPAddresses(
                forHost: endpoint.host,
                deadline: deadline,
                using: hostAddressResolver
            )
        } catch {
            return RouteDiagnosticResult(route: route, label: label, status: mapProbeError(error))
        }
        if case let .needsPersonal(denial) = await routeAccess(route, for: hostAllowance()) {
            return tierRestrictedResult(for: route, denial: denial)
        }
        guard let target = TailscaleAddressClassifier.resolveDialTarget(
            for: route,
            port: endpoint.port,
            resolvedIPs: resolvedIPs
        ) else {
            return RouteDiagnosticResult(
                route: route,
                label: label,
                status: .unreachable(reason: "Could not resolve host \(endpoint.host).")
            )
        }
        let status = await probeResolvedTarget(
            target,
            hostPublicKey: hostPublicKey,
            hostAllowance: hostAllowance,
            deadline: deadline
        )
        return RouteDiagnosticResult(route: target.effectiveRoute, label: label, status: status)
    }

    func probeResolvedTarget(
        _ target: ResolvedDialTarget,
        hostPublicKey: NoisePublicKey,
        hostAllowance: @escaping @Sendable () async -> HostAllowance,
        deadline: ContinuousClock.Instant
    ) async -> RouteDiagnosticStatus {
        guard Self.remainingSeconds(until: deadline) > 0 else {
            return .unreachable(reason: "Connection timed out.")
        }
        let prober = probeQUIC
        let engine = self
        do {
            return try await runWithDeadline(deadline) {
                var runner = StaggeredProbeRunner(
                    target: target,
                    hostPublicKey: hostPublicKey,
                    hostAllowance: hostAllowance,
                    deadline: deadline,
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
            return mapProbeError(error)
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
                status: mapProbeError(error),
                settlesRoute: !error.isAddressReachabilityFailure
            )
        }
    }

    func evaluateCloudflareRoute(
        _ route: TransportRoute,
        hostPublicKey: NoisePublicKey,
        hostAllowance: @escaping @Sendable () async -> HostAllowance,
        timeoutSeconds: TimeInterval
    ) async -> RouteDiagnosticResult {
        if case let .needsPersonal(denial) = await routeAccess(route, for: hostAllowance()) {
            return tierRestrictedResult(for: route, denial: denial)
        }
        guard let probeDualWSS else {
            return RouteDiagnosticResult(
                route: route,
                label: Self.label(for: route),
                status: .unreachable(reason: "Dual-WSS prober is not configured.")
            )
        }
        let auth = await cloudflareAuthProvider(route)
        if case let .needsPersonal(denial) = await routeAccess(route, for: hostAllowance()) {
            return tierRestrictedResult(for: route, denial: denial)
        }
        do throws(NetworkAdapterError) {
            let latencyMs = try await probeDualWSS(route, auth, hostPublicKey, timeoutSeconds)
            return RouteDiagnosticResult(
                route: route,
                label: Self.label(for: route),
                status: .reachable(latencyMs: max(0, latencyMs))
            )
        } catch {
            return RouteDiagnosticResult(
                route: route,
                label: Self.label(for: route),
                status: mapProbeError(error)
            )
        }
    }

    func tierRestrictedResult(for route: TransportRoute, denial: RouteDenial) -> RouteDiagnosticResult {
        RouteDiagnosticResult(
            route: route,
            label: Self.label(for: route),
            status: Self.tierRestrictedStatus(for: denial)
        )
    }

    static func remainingSeconds(until deadline: ContinuousClock.Instant) -> TimeInterval {
        let diff = deadline - ContinuousClock.now
        return Double(diff.components.seconds)
            + Double(diff.components.attoseconds) / 1_000_000_000_000_000_000.0
    }

    func mapProbeError(_ error: NetworkAdapterError) -> RouteDiagnosticStatus {
        if let tunnelStatus = mapCloudflareProbeError(error) {
            return tunnelStatus
        }
        switch error {
        case let .tailscalePeerDenied(reason):
            return .peerDeniedByHost(reason: "Tailscale access denied: \(reason)")
        case let .tailscaleLocalAPIUnavailable(reason):
            return .unreachable(reason: "Tailscale LocalAPI unavailable: \(reason)")
        case .unauthorizedPeer, .noise:
            return .authFailed(reason: "Host rejected this Client key. Re-pair if this device was revoked.")
        case .hostBusy:
            return .unreachable(reason: "Host is busy with another active Client.")
        case .requestTimedOut:
            return .unreachable(reason: "Connection timed out.")
        case let .connectionFailed(reason):
            return .unreachable(reason: reason)
        case .connectionClosed:
            return .unreachable(reason: "Connection closed before handshake completed.")
        default:
            return .unreachable(reason: "\(error)")
        }
    }

    func mapCloudflareProbeError(_ error: NetworkAdapterError) -> RouteDiagnosticStatus? {
        switch error {
        case let .cloudflareAccessUnauthorized(reason):
            .authFailed(reason: "Cloudflare Access sign-in required: \(reason)")
        case let .cloudflareAccessForbidden(reason):
            .authFailed(reason: "Cloudflare Access denied: \(reason)")
        case let .cloudflareJWKSUnavailable(reason):
            .unreachable(reason: "Cloudflare Access JWKS unavailable: \(reason)")
        case .quickTunnelDisabled:
            .unreachable(reason: "Host Quick Tunnel is turned off.")
        case .quickTunnelExpired:
            .unreachable(reason: "Host Quick Tunnel session expired.")
        case .quickTunnelApprovalDenied:
            .authFailed(reason: "Host denied Quick Tunnel Pairing approval.")
        case let .dualWebSocketMediaBindFailed(reason):
            .unreachable(reason: "Dual-WSS media lane failed: \(reason)")
        case let .cloudflaredUnavailable(reason):
            .unreachable(reason: "cloudflared unavailable: \(reason)")
        default:
            nil
        }
    }
}
