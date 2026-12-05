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
        let dials = makeTailnetDials()
        let engine: ConnectionCheckEngine
        let hostKey: NoisePublicKey
        do {
            engine = try makeConnectionCheckEngine(dials: dials)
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
            await dials.end()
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

    func makeConnectionCheckEngine(dials: TailnetDialScope) throws -> ConnectionCheckEngine {
        let authStore = cloudflareAuthStore
        let authProvider: ConnectionCheckEngine.CloudflareAuthProvider = { route in
            if case let .cloudflareNamedTunnel(hostname) = route {
                return await authStore.auth(forHostname: hostname)
            }
            return .none
        }
        let identity = try identityStore.loadOrCreateStaticKey()
        let resolvedDualWSSProber = dualWSSCheckProber ?? makeDefaultDualWSSProber(identityKey: identity.key)
        let resolvedQUICProber = connectionCheckProber ?? makeDefaultQUICProber(identityKey: identity.key)
        return ConnectionCheckEngine(
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: { await dials.dialEndpoint(for: $0) },
            cloudflareAuthProvider: authProvider,
            probeQUIC: resolvedQUICProber,
            probeDualWSS: resolvedDualWSSProber
        )
    }

    private func makeDefaultQUICProber(identityKey: NoisePrivateKey) -> ConnectionCheckEngine.QUICRouteProber {
        { host, port, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: identityKey)
            let result = try await transport.probe(
                host: host,
                port: port,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            return result.latencyMs
        }
    }

    private func makeDefaultDualWSSProber(identityKey: NoisePrivateKey) -> ConnectionCheckEngine.DualWSSRouteProber {
        let resolver = dualWSSEndpointResolver
        return { route, auth, hostPublicKey, timeoutSeconds throws(NetworkAdapterError) in
            let endpoint = try resolver(route, auth)
            let client = ClientDualWebSocketTransport(clientStaticKey: identityKey)
            let result = try await client.probe(
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                timeoutSeconds: timeoutSeconds
            )
            return result.latencyMs
        }
    }

    func validatePreDialTierAccess(
        record: PairedHostRecord,
        preferredRoute: TransportRoute?
    ) async throws {
        if let preferredRoute {
            if !preferredRoute.isLocalNetwork, !effectiveEntitlement().canUseBYORemote {
                upgradePromptReason = .remoteTransport
                lastErrorMessage = ClientPairingError.remoteTransportRequiresPersonal.userMessage
                throw ClientPairingError.remoteTransportRequiresPersonal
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
            if route.isLocalNetwork {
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

    func enforcePostDialEntitlement(
        route: TransportRoute,
        transport: any ClientTransportSession,
        token: UUID
    ) async throws {
        guard !route.isLocalNetwork, !effectiveEntitlement().canUseBYORemote else {
            return
        }
        await handleConnectFailure(
            ClientPairingError.remoteTransportRequiresPersonal,
            transport: transport,
            token: token
        )
        throw ClientPairingError.remoteTransportRequiresPersonal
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
            let message: String = if let adapterError = error as? NetworkAdapterError,
                                     case let .protocolViolation(.unsupportedProtocolVersion(version)) = adapterError {
                unsupportedProtocolVersionMessage(version)
            } else {
                (error as? ClientPairingError)?.userMessage ?? "\(error)"
            }
            connectionState = .failed(message)
            lastErrorMessage = message
        }
    }

    func openTransportConnection(
        transport: TailnetPathTransportSession,
        record: PairedHostRecord,
        hostKey: NoisePublicKey,
        preferredRoute: TransportRoute?,
        token: UUID
    ) async throws -> (sas: String, route: TransportRoute) {
        let dialer = makeRouteDialer(dials: transport.dials)
        let context = InitialDialContext(
            transport: transport,
            record: record,
            hostKey: hostKey,
            preferredRoute: preferredRoute,
            discoveredHosts: discoveredHosts,
            isActive: { [weak self] in
                await MainActor.run {
                    self?.activeSessionToken == token && self?.activeConnectToken == token
                }
            },
            canUseRemote: { [weak self] in
                await MainActor.run {
                    self?.effectiveEntitlement().canUseBYORemote ?? false
                }
            }
        )
        do {
            let dialed = try await dialer.dialInitialConnection(context: context)
            await transport.dials.end()
            return dialed
        } catch {
            await transport.dials.end()
            throw error
        }
    }
}
