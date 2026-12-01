import CryptoNoise
import Darwin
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
        let effectiveRoute: TransportRoute
        if case let .localNetwork(host, _) = route {
            do {
                let resolvedIPs = try await TailscaleAddressClassifier.resolveIPAddresses(
                    forHost: host,
                    timeoutSeconds: clampedTimeout,
                    using: hostAddressResolver
                )
                effectiveRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: resolvedIPs)
            } catch {
                return RouteDiagnosticResult(
                    route: route,
                    label: Self.label(for: route),
                    status: mapProbeError(error)
                )
            }
        } else {
            effectiveRoute = route
        }
        return await evaluateClassifiedRoute(
            effectiveRoute,
            hostPublicKey: hostPublicKey,
            canUseBYORemote: canUseBYORemote,
            deadline: deadline
        )
    }

    private func evaluateClassifiedRoute(
        _ effectiveRoute: TransportRoute,
        hostPublicKey: NoisePublicKey,
        canUseBYORemote: @escaping @Sendable () async -> Bool,
        deadline: ContinuousClock.Instant
    ) async -> RouteDiagnosticResult {
        let remaining = Self.remainingSeconds(until: deadline)
        let label = Self.label(for: effectiveRoute)
        switch effectiveRoute {
        case let .localNetwork(host, port):
            let status = await runBoundedQUICProbe(
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                remainingSeconds: remaining
            )
            return RouteDiagnosticResult(route: effectiveRoute, label: label, status: status)
        case let .tailscaleDirect(host, port):
            guard await canUseBYORemote() else {
                return RouteDiagnosticResult(
                    route: effectiveRoute,
                    label: label,
                    status: .tierRestricted(
                        reason: "Vetro Personal unlocks Tailscale remote access. Local network stays available."
                    )
                )
            }
            let status = await runBoundedQUICProbe(
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                remainingSeconds: remaining
            )
            return RouteDiagnosticResult(route: effectiveRoute, label: label, status: status)
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            guard await canUseBYORemote() else {
                return RouteDiagnosticResult(
                    route: effectiveRoute,
                    label: label,
                    status: .tierRestricted(
                        reason: "Vetro Personal unlocks remote access. Local network stays available."
                    )
                )
            }
            return RouteDiagnosticResult(
                route: effectiveRoute,
                label: label,
                status: .unsupportedInRelease(
                    reason: "Cloudflare Tunnel Dual-WSS diagnostics are not enabled in this build yet."
                )
            )
        }
    }

    private func runBoundedQUICProbe(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        remainingSeconds: TimeInterval
    ) async -> RouteDiagnosticStatus {
        guard remainingSeconds > 0 else {
            return .unreachable(reason: "Connection timed out.")
        }
        return await runQUICProbe(
            host: host,
            port: port,
            hostPublicKey: hostPublicKey,
            timeoutSeconds: remainingSeconds
        )
    }

    private static func remainingSeconds(until deadline: ContinuousClock.Instant) -> TimeInterval {
        let diff = deadline - ContinuousClock.now
        return Double(diff.components.seconds)
            + Double(diff.components.attoseconds) / 1_000_000_000_000_000_000.0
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

    private func runQUICProbe(
        host: String,
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        timeoutSeconds: TimeInterval
    ) async -> RouteDiagnosticStatus {
        do {
            let latencyMs = try await probeQUIC(host, port, hostPublicKey, timeoutSeconds)
            return .reachable(latencyMs: max(0, latencyMs))
        } catch {
            return mapProbeError(error)
        }
    }

    private func mapProbeError(_ error: NetworkAdapterError) -> RouteDiagnosticStatus {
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

func runWithTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
) async throws(NetworkAdapterError) -> T {
    let clampedSeconds = max(0.05, seconds)
    do {
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(clampedSeconds))
                throw NetworkAdapterError.requestTimedOut
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw NetworkAdapterError.connectionClosed
            }
            return first
        }
    } catch let adapterError as NetworkAdapterError {
        throw adapterError
    } catch is CancellationError {
        throw .connectionClosed
    } catch {
        throw .connectionFailed(error.localizedDescription)
    }
}

public extension TailscaleAddressClassifier {
    static func isTailscaleHost(_ host: String) -> Bool {
        let normalized = normalizeIPAddress(host).lowercased()
        if isTailscaleIPAddress(normalized) {
            return true
        }
        let trimmedDot = normalized.hasSuffix(".") ? String(normalized.dropLast()) : normalized
        return trimmedDot.hasSuffix(".ts.net")
    }

    static func classifyRoute(_ route: TransportRoute, resolvedIPs: [String]) -> TransportRoute {
        guard case let .localNetwork(host, port) = route else {
            return route
        }
        let normalized = normalizeIPAddress(host)
        if isTailscaleHost(normalized) || resolvedIPs.contains(where: { isTailscaleIPAddress($0) }) {
            return .tailscaleDirect(host: normalized, port: port)
        }
        return route
    }

    static func isIPLiteral(_ host: String) -> Bool {
        let normalized = normalizeIPAddress(host)
        var addr4 = in_addr()
        if inet_pton(AF_INET, normalized, &addr4) == 1 {
            return true
        }
        var addr6 = in6_addr()
        return inet_pton(AF_INET6, normalized, &addr6) == 1
    }

    static func resolveIPAddresses(
        forHost host: String,
        timeoutSeconds: TimeInterval,
        using resolver: @escaping ConnectionCheckEngine.HostAddressResolver
    ) async throws(NetworkAdapterError) -> [String] {
        let normalized = normalizeIPAddress(host)
        guard !normalized.isEmpty else {
            return []
        }
        if isIPLiteral(normalized) {
            return [normalized]
        }
        return try await runWithTimeout(seconds: timeoutSeconds) {
            await resolver(normalized)
        }
    }

    static func resolveIPAddresses(forHost host: String) async -> [String] {
        let normalized = normalizeIPAddress(host)
        guard !normalized.isEmpty else {
            return []
        }
        if isIPLiteral(normalized) {
            return [normalized]
        }
        if Task.isCancelled {
            return []
        }
        let box = Mutex<(done: Bool, continuation: CheckedContinuation<[String], Never>?)>((false, nil))
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let shouldDispatch = box.withLock { current -> Bool in
                    guard !current.done else {
                        return false
                    }
                    current.continuation = continuation
                    return true
                }
                guard shouldDispatch else {
                    continuation.resume(returning: [])
                    return
                }
                DispatchQueue.global(qos: .utility).async {
                    let resolved = resolveHostAddressesBlocking(normalized)
                    let pending = box.withLock { current -> CheckedContinuation<[String], Never>? in
                        guard !current.done else {
                            return nil
                        }
                        current.done = true
                        let saved = current.continuation
                        current.continuation = nil
                        return saved
                    }
                    pending?.resume(returning: resolved)
                }
            }
        } onCancel: {
            let pending = box.withLock { current -> CheckedContinuation<[String], Never>? in
                guard !current.done else {
                    return nil
                }
                current.done = true
                let saved = current.continuation
                current.continuation = nil
                return saved
            }
            pending?.resume(returning: [])
        }
    }

    private static func resolveHostAddressesBlocking(_ host: String) -> [String] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        var resultPointer: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &resultPointer) == 0, let head = resultPointer else {
            return []
        }
        defer { freeaddrinfo(head) }
        var addresses: [String] = []
        var cursor: UnsafeMutablePointer<addrinfo>? = head
        while let current = cursor {
            if let formatted = formatSockaddr(current.pointee.ai_addr) {
                let normalized = normalizeIPAddress(formatted)
                if !addresses.contains(normalized) {
                    addresses.append(normalized)
                }
            }
            cursor = current.pointee.ai_next
        }
        return addresses
    }

    private static func formatSockaddr(_ pointer: UnsafePointer<sockaddr>?) -> String? {
        guard let pointer else {
            return nil
        }
        let family = Int32(pointer.pointee.sa_family)
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        if family == AF_INET {
            return pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin in
                var addr = sin.pointee.sin_addr
                guard inet_ntop(AF_INET, &addr, &buffer, socklen_t(buffer.count)) != nil else {
                    return nil
                }
                let utf8 = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                return String(bytes: utf8, encoding: .utf8)
            }
        }
        if family == AF_INET6 {
            return pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { sin6 in
                var addr = sin6.pointee.sin6_addr
                guard inet_ntop(AF_INET6, &addr, &buffer, socklen_t(buffer.count)) != nil else {
                    return nil
                }
                let utf8 = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                return String(bytes: utf8, encoding: .utf8)
            }
        }
        return nil
    }
}
