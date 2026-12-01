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
        let canUseRemote = effectiveEntitlement().canUseBYORemote
        let engine: ConnectionCheckEngine
        if let customProber = connectionCheckProber {
            engine = ConnectionCheckEngine(probeQUIC: customProber)
        } else {
            do {
                let identity = try identityStore.loadOrCreateStaticKey()
                engine = ConnectionCheckEngine(clientStaticKey: identity.key)
            } catch {
                if connectionCheckGeneration == generation {
                    isRunningConnectionCheck = false
                    lastErrorMessage = "\(error)"
                }
                return
            }
        }
        let hostKey: NoisePublicKey
        do {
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
                canUseBYORemote: canUseRemote,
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

    func addOrUpdateRoute(
        _ route: TransportRoute,
        for host: PairedHostRecord
    ) async {
        var routes = host.parsedRoutes
        if !routes.contains(route) {
            routes.append(route)
        }
        let canonical = routes
            .sorted { $0.priorityRank < $1.priorityRank }
            .map(\.canonicalString)
        do {
            try await hostStore.updateEndpoints(publicKeyHex: host.publicKeyHex, endpoints: canonical)
            await loadPairedHosts()
        } catch {
            lastErrorMessage = "\(error)"
        }
    }

    func validatePreDialTierAccess(
        record: PairedHostRecord,
        preferredRoute: TransportRoute?,
        canUseRemote: Bool
    ) throws {
        if let preferredRoute {
            if !preferredRoute.isLocalNetwork, !canUseRemote {
                upgradePromptReason = .remoteTransport
                lastErrorMessage = ClientPairingError.remoteTransportRequiresPersonal.userMessage
                throw ClientPairingError.remoteTransportRequiresPersonal
            }
            if preferredRoute.quicHostPort == nil {
                throw ClientPairingError.transportFailed(
                    "Cloudflare Tunnel routes are not enabled in this release yet."
                )
            }
            return
        }
        guard !canUseRemote else {
            return
        }
        let fingerprint = String(record.publicKeyHex.prefix(16))
        let hasBonjourMatch = discoveredHosts.contains { $0.hostPublicKeyFingerprint == fingerprint }
        let hasLocalRoute = record.localNetworkRoute != nil
        let hasRemoteRoute = record.parsedRoutes.contains { !$0.isLocalNetwork }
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
        canUseRemote: Bool
    ) async throws -> (sas: String, route: TransportRoute) {
        if let preferredRoute {
            return try await dialSingleRoute(
                preferredRoute,
                transport: transport,
                hostKey: hostKey,
                canUseRemote: canUseRemote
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
            hostKey: hostKey,
            canUseRemote: canUseRemote
        )
    }

    private func dialSingleRoute(
        _ route: TransportRoute,
        transport: any ClientTransportSession,
        hostKey: NoisePublicKey,
        canUseRemote: Bool
    ) async throws -> (sas: String, route: TransportRoute) {
        if !route.isLocalNetwork, !canUseRemote {
            throw ClientPairingError.remoteTransportRequiresPersonal
        }
        guard let hostPort = route.quicHostPort else {
            throw ClientPairingError.transportFailed(
                "Cloudflare Tunnel routes are not enabled in this release yet."
            )
        }
        let sas = try await transport.connect(
            host: hostPort.host,
            port: hostPort.port,
            hostPublicKey: hostKey
        )
        return (sas, route)
    }

    private func dialRecordedRoutes(
        _ routes: [TransportRoute],
        transport: any ClientTransportSession,
        hostKey: NoisePublicKey,
        canUseRemote: Bool
    ) async throws -> (sas: String, route: TransportRoute) {
        var lastError: Error?
        var attemptedAnyRoute = false
        var skippedRemoteForTier = false
        for route in routes {
            if Task.isCancelled {
                throw ClientPairingError.transportFailed("Connection cancelled.")
            }
            if !route.isLocalNetwork, !canUseRemote {
                skippedRemoteForTier = true
                continue
            }
            guard let hostPort = route.quicHostPort else {
                continue
            }
            attemptedAnyRoute = true
            do {
                let sas = try await transport.connect(
                    host: hostPort.host,
                    port: hostPort.port,
                    hostPublicKey: hostKey
                )
                return (sas, route)
            } catch {
                lastError = error
                if Self.isDefinitiveReconnectRejection(error) {
                    throw error
                }
            }
        }
        if !attemptedAnyRoute, skippedRemoteForTier {
            throw ClientPairingError.remoteTransportRequiresPersonal
        }
        throw lastError ?? ClientPairingError.transportFailed("No reachable host endpoints.")
    }

    private static func isDefinitiveReconnectRejection(_ error: NetworkAdapterError) -> Bool {
        switch error {
        case .unauthorizedPeer, .tailscalePeerDenied, .hostBusy, .noise:
            true
        case .identityGenerationFailed,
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
