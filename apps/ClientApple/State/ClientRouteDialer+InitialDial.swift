import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

struct InitialDialContext: Sendable {
    let transport: any ClientTransportSession
    let record: PairedHostRecord
    let hostKey: NoisePublicKey
    let preferredRoute: TransportRoute?
    let discoveredHosts: [DiscoveredLocalHost]
    let preferRemoteOverLocalNetwork: Bool
    let isActive: @Sendable () async -> Bool
    let hostAllowance: @Sendable () async -> HostAllowance

    func access(_ route: TransportRoute) async -> RouteAccess {
        await routeAccess(route, for: hostAllowance())
    }
}

extension ClientRouteDialer {
    private enum ReconnectDialResolution {
        case ready(ResolvedDialTarget)
        case readyDualWSS(TransportRoute, DualWebSocketEndpoint)
        case blockedByTier(RouteDenial)
        case unresolvable(TransportRoute)
    }

    private enum RecordedDialOutcome {
        case connected(String, TransportRoute)
        case blockedByTier(RouteDenial)
        case failed(Error)
    }

    func resolveDialTarget(_ route: TransportRoute) async -> ResolvedDialTarget? {
        guard let endpoint = await route.quicDialEndpoint(tailnet: tailnetDialEndpoint) else {
            return nil
        }
        let resolvedIPs = await (try? TailscaleAddressClassifier.resolveIPAddresses(
            forHost: endpoint.host,
            timeoutSeconds: 2.0,
            using: hostAddressResolver
        )) ?? []
        return TailscaleAddressClassifier.resolveDialTarget(for: route, port: endpoint.port, resolvedIPs: resolvedIPs)
    }

    func dialInitialConnection(context: InitialDialContext) async throws -> (sas: String, route: TransportRoute) {
        if let preferredRoute = context.preferredRoute {
            return try await dialSingleRoute(preferredRoute, context: context)
        }
        guard await context.isActive() else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        let fingerprint = String(context.record.publicKeyHex.prefix(16))
        if !context.preferRemoteOverLocalNetwork,
           let discovered = context.discoveredHosts.first(where: { $0.hostPublicKeyFingerprint == fingerprint }) {
            do throws(NetworkAdapterError) {
                let sas = try await context.transport.connect(
                    endpoint: discovered.endpoint,
                    hostPublicKey: context.hostKey
                )
                let lanRoute = context.record.localNetworkRoute
                    ?? .localNetwork(host: discovered.serviceName, port: discovered.port)
                return (sas, lanRoute)
            } catch {
                if isInitialDialFatal(error) {
                    throw error
                }
            }
        }
        return try await dialRecordedRoutes(context.record.parsedRoutes, context: context)
    }

    private func dialSingleRoute(
        _ route: TransportRoute,
        context: InitialDialContext
    ) async throws -> (sas: String, route: TransportRoute) {
        switch try await resolveAuthorizedDialTarget(route, context: context) {
        case let .blockedByTier(denial):
            throw ClientPairingError.routeNeedsPersonal(denial)
        case let .unresolvable(effectiveRoute):
            throw ClientPairingError.transportFailed(
                "Could not resolve route \(effectiveRoute.canonicalString)."
            )
        case let .ready(target):
            try await dialTargetHosts(target, context: context)
        case let .readyDualWSS(wssRoute, endpoint):
            try await dialDualWSSTarget(route: wssRoute, endpoint: endpoint, context: context)
        }
    }

    static func initialDialCandidateRoutes(
        from routes: [TransportRoute],
        preferRemoteOverLocalNetwork: Bool
    ) -> [TransportRoute] {
        if preferRemoteOverLocalNetwork,
           routes.contains(where: { !$0.isLocalNetwork }) {
            return routes.filter { !$0.isLocalNetwork }
        }
        return routes
    }

    private func dialRecordedRoutes(
        _ routes: [TransportRoute],
        context: InitialDialContext
    ) async throws -> (sas: String, route: TransportRoute) {
        let candidateRoutes = Self.initialDialCandidateRoutes(
            from: routes,
            preferRemoteOverLocalNetwork: context.preferRemoteOverLocalNetwork
        )
        var lastError: Error?
        var routeDenial: RouteDenial?
        for route in candidateRoutes {
            let resolution = try await resolveAuthorizedDialTarget(route, context: context)
            switch resolution {
            case let .blockedByTier(denial):
                routeDenial = routeDenial ?? denial
            case let .unresolvable(effectiveRoute):
                lastError = ClientPairingError.transportFailed(
                    "Could not resolve route \(effectiveRoute.canonicalString)."
                )
            case .ready, .readyDualWSS:
                switch try await attemptResolvedDial(resolution, context: context) {
                case let .connected(sas, activeRoute):
                    return (sas, activeRoute)
                case let .blockedByTier(denial):
                    routeDenial = routeDenial ?? denial
                case let .failed(error):
                    lastError = error
                }
            }
        }
        if let routeDenial {
            throw ClientPairingError.routeNeedsPersonal(routeDenial)
        }
        throw lastError ?? ClientPairingError.transportFailed("No reachable host endpoints.")
    }

    private func attemptResolvedDial(
        _ resolution: ReconnectDialResolution,
        context: InitialDialContext
    ) async throws -> RecordedDialOutcome {
        do {
            switch resolution {
            case let .ready(target):
                let result = try await dialTargetHosts(target, context: context)
                return .connected(result.sas, result.route)
            case let .readyDualWSS(wssRoute, endpoint):
                let result = try await dialDualWSSTarget(route: wssRoute, endpoint: endpoint, context: context)
                return .connected(result.sas, result.route)
            case let .blockedByTier(denial):
                return .blockedByTier(denial)
            case let .unresolvable(effectiveRoute):
                return .failed(ClientPairingError.transportFailed(
                    "Could not resolve route \(effectiveRoute.canonicalString)."
                ))
            }
        } catch let ClientPairingError.routeNeedsPersonal(denial) {
            return .blockedByTier(denial)
        } catch let adapterError as NetworkAdapterError {
            let stillActive = await context.isActive()
            if !stillActive || isInitialDialFatal(adapterError) {
                throw adapterError
            }
            return .failed(adapterError)
        } catch {
            let stillActive = await context.isActive()
            if !stillActive {
                throw error
            }
            return .failed(error)
        }
    }

    private func resolveAuthorizedDialTarget(
        _ route: TransportRoute,
        context: InitialDialContext
    ) async throws -> ReconnectDialResolution {
        guard !Task.isCancelled, await context.isActive() else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        if case let .needsPersonal(denial) = await context.access(route) {
            return .blockedByTier(denial)
        }
        if route.isCloudflareTunnel {
            let auth = await cloudflareAuthProvider(route)
            guard !Task.isCancelled, await context.isActive() else {
                throw ClientPairingError.transportFailed("Connection cancelled.")
            }
            if case let .needsPersonal(denial) = await context.access(route) {
                return .blockedByTier(denial)
            }
            guard let endpoint = try? dualWSSEndpointResolver(route, auth) else {
                return .unresolvable(route)
            }
            return .readyDualWSS(route, endpoint)
        }
        let resolved = await resolveDialTarget(route)
        guard !Task.isCancelled, await context.isActive() else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        if case let .needsPersonal(denial) = await context.access(route) {
            return .blockedByTier(denial)
        }
        guard let resolved else {
            return .unresolvable(route)
        }
        return .ready(resolved)
    }

    private func dialDualWSSTarget(
        route: TransportRoute,
        endpoint: DualWebSocketEndpoint,
        context: InitialDialContext
    ) async throws -> (sas: String, route: TransportRoute) {
        guard !Task.isCancelled, await context.isActive() else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        if case let .needsPersonal(denial) = await context.access(route) {
            throw ClientPairingError.routeNeedsPersonal(denial)
        }
        let sas = try await context.transport.connect(dualWSSEndpoint: endpoint, hostPublicKey: context.hostKey)
        return (sas, route)
    }

    private func dialTargetHosts(
        _ target: ResolvedDialTarget,
        context: InitialDialContext
    ) async throws -> (sas: String, route: TransportRoute) {
        var lastError: Error?
        for dialHost in target.dialHosts {
            guard !Task.isCancelled, await context.isActive() else {
                throw ClientPairingError.transportFailed("Connection cancelled.")
            }
            if case let .needsPersonal(denial) = await context.access(target.effectiveRoute) {
                throw ClientPairingError.routeNeedsPersonal(denial)
            }
            do {
                let timeoutSeconds: TimeInterval = target.effectiveRoute.isLocalNetwork ? 5.0 : 15.0
                let sas = try await context.transport.connect(
                    host: dialHost,
                    port: target.port,
                    hostPublicKey: context.hostKey,
                    timeoutSeconds: timeoutSeconds
                )
                return (sas, target.effectiveRoute)
            } catch {
                lastError = error
                let stillActive = await context.isActive()
                if !stillActive
                    || isInitialDialFatal(error)
                    || !error.isAddressReachabilityFailure {
                    throw error
                }
            }
        }
        throw lastError ?? ClientPairingError.transportFailed("No reachable host endpoints.")
    }

    private func isInitialDialFatal(_ error: NetworkAdapterError) -> Bool {
        switch error {
        case .hostBusy, .protocolViolation(.unsupportedProtocolVersion):
            true
        default:
            false
        }
    }
}
