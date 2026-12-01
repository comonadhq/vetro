import CryptoNoise
import Foundation
import Synchronization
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
        var lastStatus: RouteDiagnosticStatus?
        let requiresRemoteEntitlement = if case .tailscaleDirect = target.effectiveRoute {
            true
        } else {
            false
        }
        for (index, dialHost) in target.dialHosts.enumerated() {
            if Task.isCancelled {
                return .unreachable(reason: "Connection closed before handshake completed.")
            }
            if requiresRemoteEntitlement, await !canUseBYORemote() {
                return tierRestrictedStatus()
            }
            let remaining = Self.remainingSeconds(until: deadline)
            guard remaining > 0 else {
                break
            }
            let remainingCount = target.dialHosts.count - index
            let attemptDeadline: ContinuousClock.Instant = if remainingCount > 1 {
                min(deadline, ContinuousClock.now + .seconds(remaining / Double(remainingCount)))
            } else {
                deadline
            }
            let status = await runBoundedQUICProbe(
                host: dialHost,
                port: target.port,
                hostPublicKey: hostPublicKey,
                deadline: attemptDeadline
            )
            switch status {
            case .reachable, .authFailed, .tierRestricted, .unsupportedInRelease:
                return status
            case .unreachable:
                lastStatus = status
            }
        }
        return lastStatus ?? .unreachable(reason: "Connection timed out.")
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

    func runBoundedQUICProbe(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        deadline: ContinuousClock.Instant
    ) async -> RouteDiagnosticStatus {
        let remainingSeconds = Self.remainingSeconds(until: deadline)
        guard remainingSeconds > 0 else {
            return .unreachable(reason: "Connection timed out.")
        }
        let prober = probeQUIC
        do {
            let latencyMs = try await runWithDeadline(deadline) {
                try await prober(host, port, hostPublicKey, remainingSeconds)
            }
            return .reachable(latencyMs: max(0, latencyMs))
        } catch {
            return mapProbeError(error)
        }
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

private final class DeadlineRaceBox<T: Sendable>: Sendable {
    private struct State: Sendable {
        var done = false
        var continuation: CheckedContinuation<Result<T, NetworkAdapterError>, Never>?
        var operationTask: Task<Void, Never>?
        var timerTask: Task<Void, Never>?
    }

    private struct Handles: Sendable {
        let continuation: CheckedContinuation<Result<T, NetworkAdapterError>, Never>?
        let operationTask: Task<Void, Never>?
        let timerTask: Task<Void, Never>?
    }

    private let state = Mutex(State())

    func register(_ continuation: CheckedContinuation<Result<T, NetworkAdapterError>, Never>) -> Bool {
        state.withLock { box in
            guard !box.done else {
                return false
            }
            box.continuation = continuation
            return true
        }
    }

    func attach(operationTask: Task<Void, Never>, timerTask: Task<Void, Never>) {
        let alreadyDone = state.withLock { box -> Bool in
            if box.done {
                return true
            }
            box.operationTask = operationTask
            box.timerTask = timerTask
            return false
        }
        if alreadyDone {
            DispatchQueue.global(qos: .utility).async {
                operationTask.cancel()
                timerTask.cancel()
            }
        }
    }

    func finish(_ result: Result<T, NetworkAdapterError>) {
        let handles = state.withLock { box -> Handles in
            guard !box.done else {
                return Handles(continuation: nil, operationTask: nil, timerTask: nil)
            }
            box.done = true
            let captured = Handles(
                continuation: box.continuation,
                operationTask: box.operationTask,
                timerTask: box.timerTask
            )
            box.continuation = nil
            box.operationTask = nil
            box.timerTask = nil
            return captured
        }
        handles.continuation?.resume(returning: result)
        let operationTask = handles.operationTask
        let timerTask = handles.timerTask
        if operationTask != nil || timerTask != nil {
            DispatchQueue.global(qos: .utility).async {
                operationTask?.cancel()
                timerTask?.cancel()
            }
        }
    }
}

func runWithTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
) async throws(NetworkAdapterError) -> T {
    let clampedSeconds = max(0.001, seconds)
    return try await runWithDeadline(
        ContinuousClock.now + .seconds(clampedSeconds),
        operation: operation
    )
}

func runWithDeadline<T: Sendable>(
    _ deadline: ContinuousClock.Instant,
    operation: @escaping @Sendable () async throws -> T
) async throws(NetworkAdapterError) -> T {
    if Task.isCancelled {
        throw .connectionClosed
    }
    if ContinuousClock.now >= deadline {
        throw .requestTimedOut
    }
    let race = DeadlineRaceBox<T>()
    let result: Result<T, NetworkAdapterError> = await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
            guard race.register(continuation) else {
                continuation.resume(returning: .failure(.connectionClosed))
                return
            }
            let opTask = Task {
                do {
                    try await race.finish(.success(operation()))
                } catch let adapterError as NetworkAdapterError {
                    race.finish(.failure(adapterError))
                } catch is CancellationError {
                    race.finish(.failure(.connectionClosed))
                } catch {
                    race.finish(.failure(.connectionFailed(error.localizedDescription)))
                }
            }
            let timerTask = Task {
                do {
                    try await Task.sleep(until: deadline, clock: .continuous)
                    race.finish(.failure(.requestTimedOut))
                } catch {}
            }
            race.attach(operationTask: opTask, timerTask: timerTask)
        }
    } onCancel: {
        race.finish(.failure(.connectionClosed))
    }
    return try result.get()
}
