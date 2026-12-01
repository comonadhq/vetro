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
    public typealias QUICRouteProber = @Sendable (
        String,
        UInt16,
        NoisePublicKey,
        TimeInterval
    ) async throws(NetworkAdapterError) -> Int

    private let probeQUIC: QUICRouteProber

    public init(clientStaticKey: NoisePrivateKey) {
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

    public init(probeQUIC: @escaping QUICRouteProber) {
        self.probeQUIC = probeQUIC
    }

    public func diagnoseRoutes(
        _ routes: [TransportRoute],
        hostPublicKey: NoisePublicKey,
        canUseBYORemote: Bool,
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
        let label = Self.label(for: route)
        switch route {
        case let .localNetwork(host, port):
            let status = await runQUICProbe(
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            return RouteDiagnosticResult(route: route, label: label, status: status)
        case let .tailscaleDirect(host, port):
            guard canUseBYORemote else {
                return RouteDiagnosticResult(
                    route: route,
                    label: label,
                    status: .tierRestricted(
                        reason: "Vetro Personal unlocks Tailscale remote access. Local network stays available."
                    )
                )
            }
            let status = await runQUICProbe(
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            return RouteDiagnosticResult(route: route, label: label, status: status)
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            guard canUseBYORemote else {
                return RouteDiagnosticResult(
                    route: route,
                    label: label,
                    status: .tierRestricted(
                        reason: "Vetro Personal unlocks remote access. Local network stays available."
                    )
                )
            }
            return RouteDiagnosticResult(
                route: route,
                label: label,
                status: .unsupportedInRelease(
                    reason: "Cloudflare Tunnel Dual-WSS diagnostics are not enabled in this build yet."
                )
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
