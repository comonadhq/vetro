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
        preferredRoute: TransportRoute?
    ) async throws -> (sas: String, route: TransportRoute) {
        if let preferredRoute {
            return try await dialSingleRoute(
                preferredRoute,
                transport: transport,
                hostKey: hostKey
            )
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
            hostKey: hostKey
        )
    }

    private func dialSingleRoute(
        _ route: TransportRoute,
        transport: any ClientTransportSession,
        hostKey: NoisePublicKey
    ) async throws -> (sas: String, route: TransportRoute) {
        let staticRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: [])
        if !staticRoute.isLocalNetwork, !effectiveEntitlement().canUseBYORemote {
            throw ClientPairingError.remoteTransportRequiresPersonal
        }
        let resolved = await resolveDialTarget(route)
        if !resolved.effectiveRoute.isLocalNetwork, !effectiveEntitlement().canUseBYORemote {
            throw ClientPairingError.remoteTransportRequiresPersonal
        }
        guard resolved.effectiveRoute.quicHostPort != nil else {
            throw ClientPairingError.transportFailed(
                "Cloudflare Tunnel routes are not enabled in this release yet."
            )
        }
        guard let target = resolved.target else {
            throw ClientPairingError.transportFailed(
                "Could not resolve route \(resolved.effectiveRoute.canonicalString)."
            )
        }
        return try await dialTargetHosts(target, transport: transport, hostKey: hostKey)
    }

    private func dialRecordedRoutes(
        _ routes: [TransportRoute],
        transport: any ClientTransportSession,
        hostKey: NoisePublicKey
    ) async throws -> (sas: String, route: TransportRoute) {
        var lastError: Error?
        var attemptedAnyRoute = false
        var skippedRemoteForTier = false
        for route in routes {
            if Task.isCancelled {
                throw ClientPairingError.transportFailed("Connection cancelled.")
            }
            let staticRoute = TailscaleAddressClassifier.classifyRoute(route, resolvedIPs: [])
            if !staticRoute.isLocalNetwork, !effectiveEntitlement().canUseBYORemote {
                skippedRemoteForTier = true
                continue
            }
            let resolved = await resolveDialTarget(route)
            if !resolved.effectiveRoute.isLocalNetwork, !effectiveEntitlement().canUseBYORemote {
                skippedRemoteForTier = true
                continue
            }
            guard resolved.effectiveRoute.quicHostPort != nil else {
                continue
            }
            guard let target = resolved.target else {
                lastError = ClientPairingError.transportFailed(
                    "Could not resolve route \(resolved.effectiveRoute.canonicalString)."
                )
                continue
            }
            attemptedAnyRoute = true
            do {
                return try await dialTargetHosts(target, transport: transport, hostKey: hostKey)
            } catch let pairingError as ClientPairingError where pairingError == .remoteTransportRequiresPersonal {
                skippedRemoteForTier = true
                continue
            } catch let adapterError as NetworkAdapterError {
                lastError = adapterError
                if Self.isDefinitiveReconnectRejection(adapterError) {
                    throw adapterError
                }
            } catch {
                lastError = error
            }
        }
        if !attemptedAnyRoute, skippedRemoteForTier {
            throw ClientPairingError.remoteTransportRequiresPersonal
        }
        throw lastError ?? ClientPairingError.transportFailed("No reachable host endpoints.")
    }

    private func dialTargetHosts(
        _ target: ResolvedDialTarget,
        transport: any ClientTransportSession,
        hostKey: NoisePublicKey
    ) async throws -> (sas: String, route: TransportRoute) {
        var lastError: Error?
        for dialHost in target.dialHosts {
            if Task.isCancelled {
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
                if Self.isDefinitiveReconnectRejection(error) {
                    throw error
                }
            }
        }
        throw lastError ?? ClientPairingError.transportFailed("No reachable host endpoints.")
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
             .protocolViolation:
            false
        }
    }
}
