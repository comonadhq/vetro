import CoreProtocol
import CryptoNoise
import Foundation
import Network
import NetworkAdapters
import TransportCore

struct ClientRouteDialer: Sendable {
    typealias BonjourRouteProber = @Sendable (
        DiscoveredLocalHost,
        NoisePublicKey,
        TimeInterval
    ) async throws(NetworkAdapterError) -> Int

    enum DialTarget: Sendable {
        case bonjour(DiscoveredLocalHost)
        case quic(ResolvedDialTarget)
        case dualWSS(DualWebSocketEndpoint)
    }

    struct RankedCandidate: Sendable {
        let route: TransportRoute
        let isBonjour: Bool
        let target: DialTarget
    }

    private struct PreparedCandidates: Sendable {
        let candidates: [RankedCandidate]
        let routeDenial: RouteDenial?
        let hadResolutionFailure: Bool
    }

    private enum CandidateResolutionOutcome: Sendable {
        case candidate(RankedCandidate)
        case skippedRemote(RouteDenial)
        case resolutionFailed
        case unavailable
    }

    let clientDeviceName: String
    let transportFactory: QRScannerAdapter.TransportFactory
    let connectionCheckProber: ConnectionCheckEngine.QUICRouteProber?
    let dualWSSCheckProber: ConnectionCheckEngine.DualWSSRouteProber?
    let bonjourCheckProber: BonjourRouteProber?
    let dualWSSEndpointResolver: DualWSSEndpointResolver
    let hostAddressResolver: ConnectionCheckEngine.HostAddressResolver
    let tailnetDialEndpoint: TailnetDialEndpointResolver
    let cloudflareAuthProvider: ConnectionCheckEngine.CloudflareAuthProvider
    var localProtocolFeatures: ProtocolFeatureSet = .v1Baseline

    func runFailoverCycle(context: FailoverCycleContext) async -> FailoverCycleOutcome {
        guard await context.isValid(), !Task.isCancelled else {
            return .cancelled
        }
        let prepared = await prepareRankedCandidates(context: context)
        guard await context.isValid(), !Task.isCancelled else {
            return .cancelled
        }
        guard !prepared.candidates.isEmpty else {
            if prepared.hadResolutionFailure {
                return .failed("Could not resolve host address", routeDenial: prepared.routeDenial)
            }
            return .noEligibleRoutes(routeDenial: prepared.routeDenial)
        }
        let now = ContinuousClock.now
        let timeout = Duration.milliseconds(Int64(context.config.probeTimeoutSeconds * 1000))
        let schedule = prepared.candidates.enumerated().map { index, candidate in
            let startAt = now + (context.config.staggerDelay * index)
            return ScheduledRouteProbe(route: candidate.route, startAt: startAt, deadline: startAt + timeout)
        }
        let candidateByRoute = Dictionary(
            prepared.candidates.map { ($0.route, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let probeOutcome = await OrderedRouteProbe.preferred(
            schedule,
            isHostWideTerminal: OrderedRouteProbe.defaultHostWideTerminal
        ) { scheduled throws(NetworkAdapterError) -> Int in
            guard let candidate = candidateByRoute[scheduled.route] else {
                throw .connectionFailed("Route candidate missing")
            }
            return try await probeCandidate(candidate, deadline: scheduled.deadline, context: context)
        }
        guard await context.isValid(), !Task.isCancelled else {
            return .cancelled
        }
        switch probeOutcome {
        case let .terminal(error):
            if case let .protocolViolation(.unsupportedProtocolVersion(version)) = error {
                return .incompatibleProtocolVersion(version)
            }
            return .hostWideRejected(error)
        case let .exhausted(lastError):
            return .failed(lastError.map { "\($0)" }, routeDenial: prepared.routeDenial)
        case .cancelled:
            return .cancelled
        case let .selected(winningIndex, _, _):
            return await dialSuffix(
                Array(prepared.candidates[winningIndex...]),
                routeDenial: prepared.routeDenial,
                context: context
            )
        }
    }

    private func prepareRankedCandidates(
        context: FailoverCycleContext
    ) async -> PreparedCandidates {
        var collected: [RankedCandidate] = []
        var routeDenial: RouteDenial?
        var hadResolutionFailure = false
        let fingerprint = String(context.record.publicKeyHex.prefix(16))
        if let discovered = context.discoveredHosts.first(where: { $0.hostPublicKeyFingerprint == fingerprint }) {
            let route = TransportRoute.localNetwork(host: discovered.serviceName, port: discovered.port)
            collected.append(RankedCandidate(route: route, isBonjour: true, target: .bonjour(discovered)))
        }
        for route in context.record.parsedRoutes {
            guard await context.isValid(), !Task.isCancelled else {
                return PreparedCandidates(
                    candidates: [],
                    routeDenial: routeDenial,
                    hadResolutionFailure: false
                )
            }
            switch await resolveFailoverCandidate(route, context: context) {
            case let .candidate(candidate):
                collected.append(candidate)
            case let .skippedRemote(denial):
                routeDenial = routeDenial ?? denial
            case .resolutionFailed:
                hadResolutionFailure = true
            case .unavailable:
                break
            }
        }
        let ranked = await rankAndFilterCandidates(collected, routeDenial: routeDenial, context: context)
        return PreparedCandidates(
            candidates: ranked.candidates,
            routeDenial: ranked.routeDenial,
            hadResolutionFailure: hadResolutionFailure
        )
    }

    private func resolveFailoverCandidate(
        _ route: TransportRoute,
        context: FailoverCycleContext
    ) async -> CandidateResolutionOutcome {
        if case let .needsPersonal(denial) = await context.access(route) {
            return .skippedRemote(denial)
        }
        if route.isCloudflareTunnel {
            let auth = await cloudflareAuthProvider(route)
            guard await context.isValid(), !Task.isCancelled else {
                return .unavailable
            }
            if case let .needsPersonal(denial) = await context.access(route) {
                return .skippedRemote(denial)
            }
            guard let endpoint = try? dualWSSEndpointResolver(route, auth) else {
                return .resolutionFailed
            }
            return .candidate(RankedCandidate(route: route, isBonjour: false, target: .dualWSS(endpoint)))
        }
        let resolved = await resolveDialTarget(route)
        guard await context.isValid(), !Task.isCancelled else {
            return .unavailable
        }
        if case let .needsPersonal(denial) = await context.access(route) {
            return .skippedRemote(denial)
        }
        guard let resolved else {
            return .resolutionFailed
        }
        return .candidate(RankedCandidate(route: route, isBonjour: false, target: .quic(resolved)))
    }

    private func rankAndFilterCandidates(
        _ collected: [RankedCandidate],
        routeDenial: RouteDenial?,
        context: FailoverCycleContext
    ) async -> (candidates: [RankedCandidate], routeDenial: RouteDenial?) {
        var filtered: [RankedCandidate] = []
        var finalDenial = routeDenial
        for candidate in collected {
            switch await context.access(candidate.route) {
            case .allowed:
                filtered.append(candidate)
            case let .needsPersonal(denial):
                finalDenial = finalDenial ?? denial
            }
        }
        let sorted = filtered.enumerated().sorted { lhs, rhs in
            if lhs.element.route.priorityRank != rhs.element.route.priorityRank {
                return lhs.element.route.priorityRank < rhs.element.route.priorityRank
            }
            if lhs.element.isBonjour != rhs.element.isBonjour {
                return lhs.element.isBonjour
            }
            return lhs.offset < rhs.offset
        }.map(\.element)
        var seen: Set<TransportRoute> = []
        let deduped = sorted.filter { seen.insert($0.route).inserted }
        return (deduped, finalDenial)
    }

    private func probeCandidate(
        _ candidate: RankedCandidate,
        deadline: ContinuousClock.Instant,
        context: FailoverCycleContext
    ) async throws(NetworkAdapterError) -> Int {
        guard !Task.isCancelled, await context.isValid(), await context.access(candidate.route) == .allowed else {
            throw .connectionClosed
        }
        let lifetime = CompositeSocketLifetime()
        return try await withSocketDeadline(deadline, lifetime: lifetime) {
            try await self.executeProbeCandidate(candidate, deadline: deadline, lifetime: lifetime, context: context)
        }
    }

    private func executeProbeCandidate(
        _ candidate: RankedCandidate,
        deadline: ContinuousClock.Instant,
        lifetime: CompositeSocketLifetime,
        context: FailoverCycleContext
    ) async throws(NetworkAdapterError) -> Int {
        let remaining = try remainingProbeSeconds(until: deadline)
        switch candidate.target {
        case let .bonjour(discovered):
            if let custom = bonjourCheckProber {
                return try await custom(discovered, context.hostKey, remaining)
            }
            let quic = ClientQuicTransport(clientStaticKey: context.identityKey)
            lifetime.register(abort: { Task { await quic.close() } }, waitForClosure: { await quic.close() })
            return try await quic.probe(
                endpoint: discovered.endpoint,
                hostPublicKey: context.hostKey,
                timeoutSeconds: remaining
            ).latencyMs
        case let .quic(target):
            return try await probeQuicTarget(target, deadline: deadline, lifetime: lifetime, context: context)
        case let .dualWSS(endpoint):
            if let custom = dualWSSCheckProber {
                let auth = await cloudflareAuthProvider(candidate.route)
                let postAuthRemaining = try remainingProbeSeconds(until: deadline)
                return try await custom(candidate.route, auth, context.hostKey, postAuthRemaining)
            }
            let wss = ClientDualWebSocketTransport(clientStaticKey: context.identityKey)
            lifetime.register(abort: { Task { await wss.close() } }, waitForClosure: { await wss.close() })
            return try await wss.probe(
                endpoint: endpoint,
                hostPublicKey: context.hostKey,
                timeoutSeconds: remaining
            ).latencyMs
        }
    }

    private func probeQuicTarget(
        _ target: ResolvedDialTarget,
        deadline: ContinuousClock.Instant,
        lifetime: CompositeSocketLifetime,
        context: FailoverCycleContext
    ) async throws(NetworkAdapterError) -> Int {
        var lastError: NetworkAdapterError = .connectionFailed("No dial hosts")
        for dialHost in target.dialHosts {
            guard !Task.isCancelled, await context.isValid(),
                  await context.access(target.effectiveRoute) == .allowed else {
                throw .connectionClosed
            }
            let remaining = try remainingProbeSeconds(until: deadline)
            do throws(NetworkAdapterError) {
                if let custom = connectionCheckProber {
                    return try await custom(
                        dialHost,
                        target.port,
                        context.hostKey,
                        remaining
                    )
                }
                let quic = ClientQuicTransport(clientStaticKey: context.identityKey)
                lifetime.register(abort: { Task { await quic.close() } }, waitForClosure: { await quic.close() })
                return try await quic.probe(
                    host: dialHost,
                    port: target.port,
                    hostPublicKey: context.hostKey,
                    timeoutSeconds: remaining
                ).latencyMs
            } catch {
                lastError = error
                if OrderedRouteProbe.defaultHostWideTerminal(error) || !error.isAddressReachabilityFailure {
                    throw error
                }
            }
        }
        throw lastError
    }

    private func remainingProbeSeconds(
        until deadline: ContinuousClock.Instant
    ) throws(NetworkAdapterError) -> TimeInterval {
        let remaining = deadline - ContinuousClock.now
        guard remaining > .zero else {
            throw .requestTimedOut
        }
        return Double(remaining.components.seconds)
            + Double(remaining.components.attoseconds) / 1_000_000_000_000_000_000.0
    }
}
