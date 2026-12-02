import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

extension WorkspaceStore {
    func runConnectionCheck(
        for host: PairedHostRecord,
        timeoutSeconds: TimeInterval = 5.0
    ) async {
        connectionCheckTask?.cancel()
        connectionCheckGeneration &+= 1
        let generation = connectionCheckGeneration
        if diagnosticHost?.publicKeyHex != host.publicKeyHex {
            diagnosticResults = []
        }
        diagnosticHost = host
        isRunningConnectionCheck = true

        let routes = host.parsedRoutes
        let engine: ConnectionCheckEngine
        let hostKey: NoisePublicKey
        do {
            engine = try makeConnectionCheckEngine()
            hostKey = try host.noisePublicKey()
        } catch {
            if connectionCheckGeneration == generation {
                isRunningConnectionCheck = false
                lastErrorMessage = "\(error)"
            }
            return
        }

        let task = Task { @MainActor [weak self] in
            let results = await engine.diagnoseRoutes(
                routes,
                hostPublicKey: hostKey,
                canUseBYORemote: { [weak self] in
                    await MainActor.run {
                        self?.effectiveEntitlement().canUseBYORemote ?? false
                    }
                },
                timeoutSeconds: timeoutSeconds
            )
            guard let self,
                  !Task.isCancelled,
                  self.connectionCheckGeneration == generation
            else {
                return
            }
            self.diagnosticResults = results
            self.isRunningConnectionCheck = false
        }
        connectionCheckTask = task
        await task.value
    }

    func cancelConnectionCheck() {
        connectionCheckGeneration &+= 1
        connectionCheckTask?.cancel()
        connectionCheckTask = nil
        isRunningConnectionCheck = false
    }

    private func makeConnectionCheckEngine() throws -> ConnectionCheckEngine {
        if let customProber = connectionCheckProber {
            return ConnectionCheckEngine(
                hostAddressResolver: hostAddressResolver,
                probeQUIC: customProber
            )
        }
        let identity = try identityStore.loadOrCreateStaticKey()
        return ConnectionCheckEngine(
            clientStaticKey: identity.key,
            hostAddressResolver: hostAddressResolver
        )
    }

    func validatePreDialTierAccess(
        record: PairedHostRecord,
        preferredRoute: TransportRoute?
    ) async throws {
        if let preferredRoute {
            let effectiveRoute = await resolveEffectiveRoute(preferredRoute)
            if !effectiveRoute.isLocalNetwork, !effectiveEntitlement().canUseBYORemote {
                upgradePromptReason = .remoteTransport
                lastErrorMessage = ClientPairingError.remoteTransportRequiresPersonal.userMessage
                throw ClientPairingError.remoteTransportRequiresPersonal
            }
            if effectiveRoute.quicHostPort == nil {
                throw ClientPairingError.transportFailed(
                    "Cloudflare Tunnel routes are not enabled in this release yet."
                )
            }
            return
        }
        guard !effectiveEntitlement().canUseBYORemote else {
            return
        }
        let fingerprint = String(record.publicKeyHex.prefix(16))
        let hasBonjourMatch = discoveredHosts.contains { $0.hostPublicKeyFingerprint == fingerprint }
        var hasLocalRoute = false
        var hasRemoteRoute = false
        for route in record.parsedRoutes {
            let effective = await resolveEffectiveRoute(route)
            if effective.isLocalNetwork {
                hasLocalRoute = true
            } else {
                hasRemoteRoute = true
            }
        }
        if !hasBonjourMatch, !hasLocalRoute, hasRemoteRoute {
            upgradePromptReason = .remoteTransport
            lastErrorMessage = ClientPairingError.remoteTransportRequiresPersonal.userMessage
            throw ClientPairingError.remoteTransportRequiresPersonal
        }
    }

    func handleConnectFailure(
        _ error: Error,
        transport: any ClientTransportSession,
        token: UUID
    ) async {
        await transport.close()
        if let pairingError = error as? ClientPairingError, pairingError == .remoteTransportRequiresPersonal {
            upgradePromptReason = .remoteTransport
        }
        if activeSessionToken == token {
            activeTransport = nil
            activeConnectedHostPublicKeyHex = nil
            activeTransportRoute = nil
            activeHostAccessLevel = .fullControl
            let message = (error as? ClientPairingError)?.userMessage ?? "\(error)"
            connectionState = .failed(message)
            lastErrorMessage = message
        }
    }

    func openTransportConnection(
        transport: any ClientTransportSession,
        record: PairedHostRecord,
        hostKey: NoisePublicKey,
        preferredRoute: TransportRoute?,
        token: UUID
    ) async throws -> (sas: String, route: TransportRoute) {
        if let preferredRoute {
            return try await dialSingleRoute(
                preferredRoute,
                transport: transport,
                hostKey: hostKey,
                token: token
            )
        }
        guard isActiveConnectToken(token) else {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        let fingerprint = String(record.publicKeyHex.prefix(16))
        if let discovered = discoveredHosts.first(where: { $0.hostPublicKeyFingerprint == fingerprint }),
           let sas = try? await transport.connect(endpoint: discovered.endpoint, hostPublicKey: hostKey) {
            let lanRoute = record.localNetworkRoute
                ?? .localNetwork(host: discovered.serviceName, port: discovered.port)
            return (sas, lanRoute)
        }
        return try await dialRecordedRoutes(
            record.parsedRoutes,
            transport: transport,
            hostKey: hostKey,
            token: token
        )
    }

    private enum ReconnectDialResolution {
        case ready(ResolvedDialTarget)
        case blockedByTier
        case unsupported
        case unresolvable(TransportRoute)
    }

    private func dialSingleRoute(
        _ route: TransportRoute,
        transport: any ClientTransportSession,
        hostKey: NoisePublicKey,
        token: UUID
    ) async throws -> (sas: String, route: TransportRoute) {
        switch try await resolveAuthorizedDialTarget(route, token: token) {
        case .blockedByTier:
            throw ClientPairingError.remoteTransportRequiresPersonal
        case .unsupported:
            throw ClientPairingError.transportFailed(
                "Cloudflare Tunnel routes are not enabled in this release yet."
            )
        case let .unresolvable(effectiveRoute):
            throw ClientPairingError.transportFailed(
                "Could not resolve route \(effectiveRoute.canonicalString)."
            )
        case let .ready(target):
            try await dialTargetHosts(target, transport: transport, hostKey: hostKey, token: token)
        }
    }

    private func dialRecordedRoutes(
        _ routes: [TransportRoute],
        transport: any ClientTransportSession,
        hostKey: NoisePublicKey,
        token: UUID
    ) async throws -> (sas: String, route: TransportRoute) {
        var lastError: Error?
        var attemptedAnyRoute = false
        var skippedRemoteForTier = false
        for route in routes {
            switch try await resolveAuthorizedDialTarget(route, token: token) {
            case .blockedByTier:
                skippedRemoteForTier = true
            case .unsupported:
                continue
            case let .unresolvable(effectiveRoute):
                lastError = ClientPairingError.transportFailed(
                    "Could not resolve route \(effectiveRoute.canonicalString)."
                )
            case let .ready(target):
                attemptedAnyRoute = true
                do {
                    return try await dialTargetHosts(target, transport: transport, hostKey: hostKey, token: token)
                } catch let pairingError as ClientPairingError
                    where pairingError == .remoteTransportRequiresPersonal {
                    skippedRemoteForTier = true
                } catch let adapterError as NetworkAdapterError {
                    lastError = adapterError
                    if !isActiveConnectToken(token) || Self.isDefinitiveReconnectRejection(adapterError) {
                        throw adapterError
                    }
                } catch {
                    if !isActiveConnectToken(token) {
                        throw error
                    }
                    lastError = error
                }
            }
        }
        if !attemptedAnyRoute, skippedRemoteForTier {
            throw ClientPairingError.remoteTransportRequiresPersonal
        }
        throw lastError ?? ClientPairingError.transportFailed("No reachable host endpoints.")
    }

    private func resolveAuthorizedDialTarget(
        _ route: TransportRoute,
        token: UUID
    ) async throws -> ReconnectDialResolution {
        if Task.isCancelled || !isActiveConnectToken(token) {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        let staticRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: [])
        if !staticRoute.isLocalNetwork, !effectiveEntitlement().canUseBYORemote {
            return .blockedByTier
        }
        let resolved = await resolveDialTarget(route)
        if Task.isCancelled || !isActiveConnectToken(token) {
            throw ClientPairingError.transportFailed("Connection cancelled.")
        }
        if !resolved.effectiveRoute.isLocalNetwork, !effectiveEntitlement().canUseBYORemote {
            return .blockedByTier
        }
        guard resolved.effectiveRoute.quicHostPort != nil else {
            return .unsupported
        }
        guard let target = resolved.target else {
            return .unresolvable(resolved.effectiveRoute)
        }
        return .ready(target)
    }

    private func dialTargetHosts(
        _ target: ResolvedDialTarget,
        transport: any ClientTransportSession,
        hostKey: NoisePublicKey,
        token: UUID
    ) async throws -> (sas: String, route: TransportRoute) {
        var lastError: Error?
        for dialHost in target.dialHosts {
            if Task.isCancelled || !isActiveConnectToken(token) {
                throw ClientPairingError.transportFailed("Connection cancelled.")
            }
            if !target.effectiveRoute.isLocalNetwork, !effectiveEntitlement().canUseBYORemote {
                throw lastError ?? ClientPairingError.remoteTransportRequiresPersonal
            }
            do {
                let sas = try await transport.connect(
                    host: dialHost,
                    port: target.port,
                    hostPublicKey: hostKey
                )
                return (sas, target.effectiveRoute)
            } catch {
                lastError = error
                if !isActiveConnectToken(token)
                    || Self.isDefinitiveReconnectRejection(error)
                    || !error.isAddressReachabilityFailure {
                    throw error
                }
            }
        }
        throw lastError ?? ClientPairingError.transportFailed("No reachable host endpoints.")
    }

    private func isActiveConnectToken(_ token: UUID) -> Bool {
        activeSessionToken == token && activeConnectToken == token
    }

    private func resolveEffectiveRoute(_ route: TransportRoute) async -> TransportRoute {
        let staticRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: [])
        if !staticRoute.isLocalNetwork {
            return staticRoute
        }
        return await resolveDialTarget(route).effectiveRoute
    }

    private func resolveDialTarget(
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

    private static func isDefinitiveReconnectRejection(_ error: NetworkAdapterError) -> Bool {
        switch error {
        case .hostBusy:
            true
        case .unauthorizedPeer,
             .tailscalePeerDenied,
             .cloudflareAccessUnauthorized,
             .cloudflareAccessForbidden,
             .quickTunnelApprovalDenied,
             .noise,
             .identityGenerationFailed,
             .listenerFailed,
             .connectionFailed,
             .connectionClosed,
             .requestTimedOut,
             .invalidHandshakeHeader,
             .messageTooLarge,
             .pairingNotActive,
             .pairingTokenExpired,
             .pairingTokenReplayed,
             .manualVerificationDenied,
             .peerPersistenceFailed,
             .tailscaleLocalAPIUnavailable,
             .cloudflareJWKSUnavailable,
             .quickTunnelDisabled,
             .quickTunnelExpired,
             .dualWebSocketMediaBindFailed,
             .cloudflaredUnavailable,
             .protocolViolation:
            false
        }
    }
}
