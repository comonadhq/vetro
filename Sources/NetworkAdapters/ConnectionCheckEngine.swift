import CryptoNoise
import Foundation
import TransportCore

public enum RouteDiagnosticStatus: Equatable, Sendable {
    case reachable(latencyMs: Int)
    case tierRestricted(reason: String)
    case authFailed(reason: String)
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
    public typealias QUICRouteProber = @Sendable (
        String,
        UInt16,
        NoisePublicKey,
        TimeInterval
    ) async throws(NetworkAdapterError) -> Int

    private let probeQUIC: QUICRouteProber
    private let hostAddressResolver: HostAddressResolver

    public init(
        clientStaticKey: NoisePrivateKey,
        hostAddressResolver: @escaping HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        }
    ) {
        self.hostAddressResolver = hostAddressResolver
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
    }

    public init(
        hostAddressResolver: @escaping HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        probeQUIC: @escaping QUICRouteProber
    ) {
        self.hostAddressResolver = hostAddressResolver
        self.probeQUIC = probeQUIC
    }

    public func diagnoseRoutes(
        _ routes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        canUseBYORemote: Bool,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> [RouteDiagnosticResult] {
        await diagnoseRoutes(
            routes,
            hostPublicKey: hostPublicKey,
            canUseBYORemote: { canUseBYORemote },
            timeoutSeconds: timeoutSeconds
        )
    }

    public func diagnoseRoutes(
        _ routes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        canUseBYORemote: @escaping @Sendable () async -> Bool,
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
                canUseBYORemote: canUseBYORemote,
                timeoutSeconds: timeoutSeconds
            )
            results.append(result)
        }
        return results
    }

    public func diagnoseRoute(
        _ route: TransportRoute,
        hostPublicKey: NoisePublicKey,
        canUseBYORemote: Bool,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> RouteDiagnosticResult {
        await diagnoseRoute(
            route,
            hostPublicKey: hostPublicKey,
            canUseBYORemote: { canUseBYORemote },
            timeoutSeconds: timeoutSeconds
        )
    }

    public func diagnoseRoute(
        _ route: TransportRoute,
        hostPublicKey: NoisePublicKey,
        canUseBYORemote: @escaping @Sendable () async -> Bool,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> RouteDiagnosticResult {
        let clampedTimeout = max(0.05, timeoutSeconds)
        let deadline = ContinuousClock.now + .seconds(clampedTimeout)
        switch route {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            return await evaluateCloudflareRoute(route, canUseBYORemote: canUseBYORemote)
        case let .tailscaleDirect(host, _):
            guard await canUseBYORemote() else {
                return tierRestrictedResult(for: route)
            }
            return await resolveAndProbeRoute(
                route,
                host: host,
                hostPublicKey: hostPublicKey,
                canUseBYORemote: canUseBYORemote,
                deadline: deadline
            )
        case let .localNetwork(host, _):
            return await resolveAndProbeRoute(
                route,
                host: host,
                hostPublicKey: hostPublicKey,
                canUseBYORemote: canUseBYORemote,
                deadline: deadline
            )
        }
    }

    public static func label(for route: TransportRoute) -> String {
        switch route {
        case .localNetwork:
            "Local Network"
        case .tailscaleDirect:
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
        host: String,
        hostPublicKey: NoisePublicKey,
        canUseBYORemote: @escaping @Sendable () async -> Bool,
        deadline: ContinuousClock.Instant
    ) async -> RouteDiagnosticResult {
        let staticRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: [])
        if case .tailscaleDirect = staticRoute, await !canUseBYORemote() {
            return tierRestrictedResult(for: staticRoute)
        }
        let resolvedIPs: [String]
        do {
            resolvedIPs = try await TailscaleAddressClassifier.resolveIPAddresses(
                forHost: host,
                deadline: deadline,
                using: hostAddressResolver
            )
        } catch {
            return RouteDiagnosticResult(
                route: staticRoute,
                label: Self.label(for: staticRoute),
                status: mapProbeError(error)
            )
        }
        let effectiveRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: resolvedIPs)
        let label = Self.label(for: effectiveRoute)
        if case .tailscaleDirect = effectiveRoute, await !canUseBYORemote() {
            return tierRestrictedResult(for: effectiveRoute)
        }
        guard let target = TailscaleAddressClassifier.resolveDialTarget(for: route, resolvedIPs: resolvedIPs) else {
            return RouteDiagnosticResult(
                route: effectiveRoute,
                label: label,
                status: .unreachable(reason: "Could not resolve host \(host).")
            )
        }
        let status = await probeResolvedTarget(
            target,
            hostPublicKey: hostPublicKey,
            canUseBYORemote: canUseBYORemote,
            deadline: deadline
        )
        return RouteDiagnosticResult(route: target.effectiveRoute, label: label, status: status)
    }

    func probeResolvedTarget(
        _ target: ResolvedDialTarget,
        hostPublicKey: NoisePublicKey,
        canUseBYORemote: @escaping @Sendable () async -> Bool,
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
                    canUseBYORemote: canUseBYORemote,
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
        canUseBYORemote: @escaping @Sendable () async -> Bool
    ) async -> RouteDiagnosticResult {
        guard await canUseBYORemote() else {
            return RouteDiagnosticResult(
                route: route,
                label: Self.label(for: route),
                status: .tierRestricted(
                    reason: "Vetro Personal unlocks remote access. Local network stays available."
                )
            )
        }
        return RouteDiagnosticResult(
            route: route,
            label: Self.label(for: route),
            status: .unsupportedInRelease(
                reason: "Cloudflare Tunnel Dual-WSS diagnostics are not enabled in this build yet."
            )
        )
    }

    func tierRestrictedResult(for route: TransportRoute) -> RouteDiagnosticResult {
        RouteDiagnosticResult(
            route: route,
            label: Self.label(for: route),
            status: tierRestrictedStatus()
        )
    }

    func tierRestrictedStatus() -> RouteDiagnosticStatus {
        .tierRestricted(
            reason: "Vetro Personal unlocks Tailscale remote access. Local network stays available."
        )
    }

    static func remainingSeconds(until deadline: ContinuousClock.Instant) -> TimeInterval {
        let diff = deadline - ContinuousClock.now
        return Double(diff.components.seconds)
            + Double(diff.components.attoseconds) / 1_000_000_000_000_000_000.0
    }

    func mapProbeError(_ error: NetworkAdapterError) -> RouteDiagnosticStatus {
        switch error {
        case let .tailscalePeerDenied(reason):
            .authFailed(reason: "Tailscale access denied: \(reason)")
        case let .tailscaleLocalAPIUnavailable(reason):
            .unreachable(reason: "Tailscale LocalAPI unavailable: \(reason)")
        case .unauthorizedPeer, .noise:
            .authFailed(reason: "Host rejected this Client key. Re-pair if this device was revoked.")
        case .hostBusy:
            .unreachable(reason: "Host is busy with another active Client.")
        case .requestTimedOut:
            .unreachable(reason: "Connection timed out.")
        case let .connectionFailed(reason):
            .unreachable(reason: reason)
        case .connectionClosed:
            .unreachable(reason: "Connection closed before handshake completed.")
        case .invalidHandshakeHeader,
             .messageTooLarge,
             .pairingNotActive,
             .pairingTokenExpired,
             .pairingTokenReplayed,
             .manualVerificationDenied,
             .identityGenerationFailed,
             .listenerFailed,
             .peerPersistenceFailed,
             .protocolViolation:
            .unreachable(reason: "\(error)")
        }
    }
}

private struct ProbeAttemptOutcome: Sendable {
    let status: RouteDiagnosticStatus
    let settlesRoute: Bool
}

private enum StaggeredProbeEvent: Sendable {
    case probeFinished(ProbeAttemptOutcome)
    case launchNext(Int)
}

private struct StaggeredProbeRunner {
    let target: ResolvedDialTarget
    let hostPublicKey: NoisePublicKey
    let canUseBYORemote: @Sendable () async -> Bool
    let deadline: ContinuousClock.Instant
    let probeAttempt: @Sendable (String, UInt16, NoisePublicKey, TimeInterval) async -> ProbeAttemptOutcome

    private let stream: AsyncStream<StaggeredProbeEvent>
    private let continuation: AsyncStream<StaggeredProbeEvent>.Continuation
    private var nextIndex = 0
    private var inFlightCount = 0
    private var lastUnreachable: RouteDiagnosticStatus?
    private var activeTasks: [Task<Void, Never>] = []
    private var staggerTask: Task<Void, Never>?

    init(
        target: ResolvedDialTarget,
        hostPublicKey: NoisePublicKey,
        canUseBYORemote: @escaping @Sendable () async -> Bool,
        deadline: ContinuousClock.Instant,
        probeAttempt: @escaping @Sendable (String, UInt16, NoisePublicKey, TimeInterval) async -> ProbeAttemptOutcome
    ) {
        self.target = target
        self.hostPublicKey = hostPublicKey
        self.canUseBYORemote = canUseBYORemote
        self.deadline = deadline
        self.probeAttempt = probeAttempt
        let pair = AsyncStream<StaggeredProbeEvent>.makeStream()
        stream = pair.stream
        continuation = pair.continuation
    }

    mutating func run() async -> RouteDiagnosticStatus {
        defer { cancelPendingAsync() }
        if let immediate = await launchNextHost() {
            return immediate
        }
        for await event in stream {
            if let settled = await handle(event) {
                return settled
            }
        }
        return lastUnreachable ?? .unreachable(reason: "Connection timed out.")
    }

    private mutating func handle(_ event: StaggeredProbeEvent) async -> RouteDiagnosticStatus? {
        switch event {
        case let .launchNext(expectedIndex):
            guard expectedIndex == nextIndex else {
                return nil
            }
            return await launchNextHost()
        case let .probeFinished(outcome):
            inFlightCount -= 1
            if outcome.settlesRoute {
                return outcome.status
            }
            lastUnreachable = outcome.status
            guard inFlightCount == 0 else {
                return nil
            }
            if nextIndex < target.dialHosts.count {
                return await launchNextHost()
            }
            return outcome.status
        }
    }

    private mutating func launchNextHost() async -> RouteDiagnosticStatus? {
        guard nextIndex < target.dialHosts.count else {
            return nil
        }
        if Task.isCancelled {
            return .unreachable(reason: "Connection closed before handshake completed.")
        }
        if case .tailscaleDirect = target.effectiveRoute, await !canUseBYORemote() {
            return .tierRestricted(
                reason: "Vetro Personal unlocks Tailscale remote access. Local network stays available."
            )
        }
        if Task.isCancelled {
            return .unreachable(reason: "Connection closed before handshake completed.")
        }
        let remaining = remainingSeconds()
        guard remaining > 0 else {
            return lastUnreachable ?? .unreachable(reason: "Connection timed out.")
        }
        let host = target.dialHosts[nextIndex]
        nextIndex += 1
        inFlightCount += 1
        let probe = probeAttempt
        let port = target.port
        let key = hostPublicKey
        let eventSink = continuation
        activeTasks.append(Task {
            let status = await probe(host, port, key, remaining)
            eventSink.yield(.probeFinished(status))
        })
        scheduleStagger(remaining: remaining)
        return nil
    }

    private mutating func scheduleStagger(remaining: TimeInterval) {
        if let previous = staggerTask {
            DispatchQueue.global(qos: .utility).async { previous.cancel() }
            staggerTask = nil
        }
        guard nextIndex < target.dialHosts.count else {
            return
        }
        let expectedIndex = nextIndex
        let remainingSlices = Double(target.dialHosts.count - nextIndex + 1)
        let staggerSeconds = min(0.25, max(0.01, remaining / remainingSlices))
        let eventSink = continuation
        staggerTask = Task {
            do {
                try await Task.sleep(for: .seconds(staggerSeconds))
                eventSink.yield(.launchNext(expectedIndex))
            } catch {}
        }
    }

    private func remainingSeconds() -> TimeInterval {
        let diff = deadline - ContinuousClock.now
        return Double(diff.components.seconds)
            + Double(diff.components.attoseconds) / 1_000_000_000_000_000_000.0
    }

    private func cancelPendingAsync() {
        continuation.finish()
        let tasksToCancel = activeTasks
        let pendingStagger = staggerTask
        DispatchQueue.global(qos: .utility).async {
            pendingStagger?.cancel()
            for task in tasksToCancel {
                task.cancel()
            }
        }
    }
}
