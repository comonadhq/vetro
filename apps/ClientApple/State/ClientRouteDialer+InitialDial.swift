import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

struct InitialDialContext: Sendable {
    let transport: any ClientTransportSession
    let record: PairedHostRecord
    let identityKey: NoisePrivateKey
    let hostKey: NoisePublicKey
    let preferredRoute: TransportRoute?
    let discoveredHosts: [DiscoveredLocalHost]
    let preferRemoteOverLocalNetwork: Bool
    var hasTailscaleSignIn = true
    let isActive: @Sendable () async -> Bool
    var onDial: @Sendable (TransportRoute) async -> Void = { _ in }

    var probe: ProbeContext {
        ProbeContext(identityKey: identityKey, hostKey: hostKey, isValid: isActive)
    }
}

extension ClientRouteDialer {
    private enum ReconnectDialResolution {
        case ready(ResolvedDialTarget)
        case readyDualWSS(TransportRoute, DualWebSocketEndpoint)
        case unresolvable(TransportRoute)
    }

    enum RecordedDialOutcome {
        case connected(String, TransportRoute)
        case failed(Error)
        case unresolvable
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
        let addresses = initialAddresses(context: context)
        guard addresses.count > 1 else {
            return try await dial(addresses, after: [], context: context)
        }
        return try await dialFirstAnswer(of: addresses, context: context)
    }

    private func dialSingleRoute(
        _ route: TransportRoute,
        context: InitialDialContext
    ) async throws -> (sas: String, route: TransportRoute) {
        await context.onDial(route)
        return switch try await resolveActiveDialTarget(route, context: context) {
        case let .unresolvable(effectiveRoute):
            throw ClientPairingError.transportFailed(ConnectionProblem.noAnswer(at: effectiveRoute))
        case let .ready(target):
            try await dialTargetHosts(target, context: context)
        case let .readyDualWSS(wssRoute, endpoint):
            try await dialDualWSSTarget(route: wssRoute, endpoint: endpoint, context: context)
        }
    }

    func attempt(_ address: SavedAddress, context: InitialDialContext) async throws -> RecordedDialOutcome {
        await context.onDial(address.route)
        switch address {
        case let .found(host):
            do throws(NetworkAdapterError) {
                let sas = try await context.transport.connect(endpoint: host.endpoint, hostPublicKey: context.hostKey)
                return .connected(sas, address.route)
            } catch let answer {
                let error = answer.heard(over: address.route)
                if isInitialDialFatal(error) {
                    throw error
                }
                return .failed(error)
            }
        case let .saved(route):
            let resolution = try await resolveActiveDialTarget(route, context: context)
            return try await attemptResolvedDial(resolution, context: context)
        }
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
            case .unresolvable:
                return .unresolvable
            }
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

    private func resolveActiveDialTarget(
        _ route: TransportRoute,
        context: InitialDialContext
    ) async throws -> ReconnectDialResolution {
        guard !Task.isCancelled, await context.isActive() else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        if route.isCloudflareTunnel {
            let auth = await cloudflareAuthProvider(route)
            guard !Task.isCancelled, await context.isActive() else {
                throw ClientPairingError.transportFailed("Connection cancelled.")
            }
            guard let endpoint = try? dualWSSEndpointResolver(route, auth) else {
                return .unresolvable(route)
            }
            return .readyDualWSS(route, endpoint)
        }
        if route.isTailscale {
            await waitForTailscale()
        }
        let resolved = await resolveDialTarget(route)
        guard !Task.isCancelled, await context.isActive() else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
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
            do {
                let timeoutSeconds: TimeInterval = target.effectiveRoute.isLocalNetwork ? 5.0 : 15.0
                let sas = try await context.transport.connect(
                    host: dialHost,
                    port: target.port,
                    hostPublicKey: context.hostKey,
                    timeoutSeconds: timeoutSeconds
                )
                return (sas, target.effectiveRoute)
            } catch let answer {
                let error = answer.heard(over: target.effectiveRoute)
                lastError = error
                let stillActive = await context.isActive()
                if !stillActive
                    || isInitialDialFatal(error)
                    || !error.isAddressReachabilityFailure {
                    throw error
                }
            }
        }
        throw lastError ?? ClientPairingError.transportFailed(ConnectionProblem.noAddress)
    }

    func isInitialDialFatal(_ error: NetworkAdapterError) -> Bool {
        switch error {
        case .hostBusy, .unauthorizedPeer, .peerPersistenceFailed, .protocolViolation(.unsupportedProtocolVersion):
            true
        default:
            false
        }
    }
}
