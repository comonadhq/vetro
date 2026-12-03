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
    let isActive: @Sendable () async -> Bool
    let canUseRemote: @Sendable () async -> Bool
}

extension ClientRouteDialer {
    private enum ReconnectDialResolution {
        case ready(ResolvedDialTarget)
        case readyDualWSS(TransportRoute, DualWebSocketEndpoint)
        case blockedByTier
        case unresolvable(TransportRoute)
    }

    private enum RecordedDialOutcome {
        case connected(String, TransportRoute)
        case blockedByTier
        case failed(Error)
    }

    func resolveEffectiveRoute(_ route: TransportRoute) async -> TransportRoute {
        let staticRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: [])
        if !staticRoute.isLocalNetwork {
            return staticRoute
        }
        return await resolveDialTarget(route).effectiveRoute
    }

    func resolveDialTarget(
        _ route: TransportRoute
    ) async -> (effectiveRoute: TransportRoute, target: ResolvedDialTarget?) {
        guard let hostPort = route.quicHostPort else {
            return (route, nil)
        }
        let resolvedIPs = await (try? TailscaleAddressClassifier.resolveIPAddresses(
            forHost: hostPort.host,
            timeoutSeconds: 2.0,
            using: hostAddressResolver
        )) ?? []
        let effectiveRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: resolvedIPs)
        let target = TailscaleAddressClassifier.resolveDialTarget(for: route, resolvedIPs: resolvedIPs)
        return (effectiveRoute, target)
    }

    func dialInitialConnection(context: InitialDialContext) async throws -> (sas: String, route: TransportRoute) {
        if let preferredRoute = context.preferredRoute {
            return try await dialSingleRoute(preferredRoute, context: context)
        }
        guard await context.isActive() else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        let fingerprint = String(context.record.publicKeyHex.prefix(16))
        if let discovered = context.discoveredHosts.first(where: { $0.hostPublicKeyFingerprint == fingerprint }) {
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
        case .blockedByTier:
            throw ClientPairingError.remoteTransportRequiresPersonal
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

    private func dialRecordedRoutes(
        _ routes: [TransportRoute],
        context: InitialDialContext
    ) async throws -> (sas: String, route: TransportRoute) {
        var lastError: Error?
        var attemptedAnyRoute = false
        var skippedRemoteForTier = false
        for route in routes {
            let resolution = try await resolveAuthorizedDialTarget(route, context: context)
            switch resolution {
            case .blockedByTier:
                skippedRemoteForTier = true
            case let .unresolvable(effectiveRoute):
                lastError = ClientPairingError.transportFailed(
                    "Could not resolve route \(effectiveRoute.canonicalString)."
                )
            case .ready, .readyDualWSS:
                attemptedAnyRoute = true
                switch try await attemptResolvedDial(resolution, context: context) {
                case let .connected(sas, activeRoute):
                    return (sas, activeRoute)
                case .blockedByTier:
                    skippedRemoteForTier = true
                case let .failed(error):
                    lastError = error
                }
            }
        }
        if !attemptedAnyRoute, skippedRemoteForTier {
            throw ClientPairingError.remoteTransportRequiresPersonal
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
            case .blockedByTier, .unresolvable:
                return .blockedByTier
            }
        } catch let pairingError as ClientPairingError where pairingError == .remoteTransportRequiresPersonal {
            return .blockedByTier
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
        let staticRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: [])
        if !staticRoute.isLocalNetwork, await !(context.canUseRemote()) {
            return .blockedByTier
        }
        if staticRoute.isCloudflareTunnel {
            let auth = await cloudflareAuthProvider(staticRoute)
            guard !Task.isCancelled, await context.isActive() else {
                throw ClientPairingError.transportFailed("Connection cancelled.")
            }
            guard await context.canUseRemote() else {
                return .blockedByTier
            }
            guard let endpoint = try? dualWSSEndpointResolver(staticRoute, auth) else {
                return .unresolvable(staticRoute)
            }
            return .readyDualWSS(staticRoute, endpoint)
        }
        let resolved = await resolveDialTarget(route)
        guard !Task.isCancelled, await context.isActive() else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        if !resolved.effectiveRoute.isLocalNetwork, await !(context.canUseRemote()) {
            return .blockedByTier
        }
        guard let target = resolved.target else {
            return .unresolvable(resolved.effectiveRoute)
        }
        return .ready(target)
    }

    private func dialDualWSSTarget(
        route: TransportRoute,
        endpoint: DualWebSocketEndpoint,
        context: InitialDialContext
    ) async throws -> (sas: String, route: TransportRoute) {
        guard !Task.isCancelled, await context.isActive() else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        guard await context.canUseRemote() else {
            throw ClientPairingError.remoteTransportRequiresPersonal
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
            if !target.effectiveRoute.isLocalNetwork, await !(context.canUseRemote()) {
                throw lastError ?? ClientPairingError.remoteTransportRequiresPersonal
            }
            do {
                let sas = try await context.transport.connect(
                    host: dialHost,
                    port: target.port,
                    hostPublicKey: context.hostKey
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
