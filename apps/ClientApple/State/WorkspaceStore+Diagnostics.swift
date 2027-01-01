import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

struct InitialRouteSelectionSnapshot {
    let preferRemoteOverLocalNetwork: Bool
    let discoveredHosts: [DiscoveredLocalHost]
}

struct PendingConnection {
    let transport: TailnetPathTransportSession
    let identityKey: NoisePrivateKey
    let hostKey: NoisePublicKey
}

struct TransportOpenRequest {
    let transport: TailnetPathTransportSession
    let record: PairedHostRecord
    let identityKey: NoisePrivateKey
    let hostKey: NoisePublicKey
    let preferredRoute: TransportRoute?
    let routeSelection: InitialRouteSelectionSnapshot
    let token: UUID
}

extension WorkspaceStore {
    func runConnectionCheck(
        for host: PairedHostRecord,
        timeoutSeconds: TimeInterval = 5.0,
        onAssignedGeneration: ((UInt64) -> Void)? = nil
    ) async {
        guard !Task.isCancelled else {
            return
        }
        connectionCheckTask?.cancel()
        connectionCheckGeneration &+= 1
        let generation = connectionCheckGeneration
        onAssignedGeneration?(generation)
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
                showProblem("The check did not start. Try again.", causedBy: error)
            }
            return
        }

        let task = Task { @MainActor [weak self] in
            let results = await engine.diagnoseRoutes(
                routes,
                hostPublicKey: hostKey,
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
            if let failure = results.last(where: { !$0.status.isReachable }) {
                self.noteSupportDetail(failure.status)
            }
            self.isRunningConnectionCheck = false
        }
        connectionCheckTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelConnectionCheck(generation: generation)
            }
        }
    }

    func cancelConnectionCheck(
        generation expectedGeneration: UInt64? = nil,
        forHostPublicKeyHex expectedHostPublicKeyHex: String? = nil
    ) {
        if let expectedGeneration, connectionCheckGeneration != expectedGeneration {
            return
        }
        if let expectedHostPublicKeyHex,
           diagnosticHost?.publicKeyHex != expectedHostPublicKeyHex {
            return
        }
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

    func makeDefaultQUICProber(identityKey: NoisePrivateKey) -> ConnectionCheckEngine.QUICRouteProber {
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

    func makeDefaultDualWSSProber(identityKey: NoisePrivateKey) -> ConnectionCheckEngine.DualWSSRouteProber {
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

    var preferRemoteOverLocalNetwork: Bool {
        lastNetworkPathSnapshot.map { $0.isSatisfied && $0.kind == .cellular } ?? false
    }

    func preparePendingConnection(
        for record: PairedHostRecord,
        token: UUID
    ) throws -> PendingConnection {
        let identity: ClientIdentityLoadResult
        let hostKey: NoisePublicKey
        do {
            identity = try identityStore.loadOrCreateStaticKey()
            hostKey = try record.noisePublicKey()
        } catch {
            let message: LocalizedStringResource = (error as? ClientPairingError)?.userMessage
                ?? SavedDataProblem.ofThisDevice
            connectionState = .failed(message)
            showProblem(message, causedBy: error)
            throw error
        }
        let transport = TailnetPathTransportSession(base: transportFactory(identity.key), dials: makeTailnetDials())
        lastErrorMessage = nil
        activeConnectedHostPublicKeyHex = record.publicKeyHex
        activeTransportRoute = nil
        connectionState = .connecting(hostName: record.hostName)
        activeSessionToken = token
        activeTransport = transport
        videoRenderer.resetForNewSession()
        return PendingConnection(transport: transport, identityKey: identity.key, hostKey: hostKey)
    }

    @discardableResult
    func handleConnectFailure(
        _ error: Error,
        transport: any ClientTransportSession,
        token: UUID
    ) async -> Bool {
        guard activeSessionToken == token, activeConnectToken == token else {
            await transport.close()
            return false
        }
        let hostKey = activeConnectedHostPublicKeyHex
        activeTransport = nil
        let teardownTask = enqueueSerializedTransportTeardown(
            transport: transport,
            hostPublicKeyHex: hostKey,
            expectedSessionToken: nil
        )
        await teardownTask.value
        guard activeSessionToken == token, activeConnectToken == token else {
            return false
        }
        activeTransport = nil
        activeConnectedHostPublicKeyHex = nil
        activeTransportRoute = nil
        if let record = pairedHosts.first(where: { $0.publicKeyHex == hostKey }),
           let end = endOfFailedConnection(error, to: record) {
            noteSupportDetail(error)
            connectionState = .failed(end.message(macName: record.hostName))
            guard hasNetwork else {
                beginAutomaticFailover(for: record)
                return true
            }
            showSessionEnd(end, of: record)
            return true
        }
        let message = ConnectionProblem.text(of: error)
        connectionState = .failed(message)
        showProblem(message, causedBy: error)
        return true
    }

    func openTransportConnection(
        _ request: TransportOpenRequest
    ) async throws -> (sas: String, route: TransportRoute) {
        let dialer = makeRouteDialer(dials: request.transport.dials)
        let token = request.token
        let context = InitialDialContext(
            transport: request.transport,
            record: request.record,
            identityKey: request.identityKey,
            hostKey: request.hostKey,
            preferredRoute: request.preferredRoute,
            discoveredHosts: request.routeSelection.discoveredHosts,
            preferRemoteOverLocalNetwork: request.routeSelection.preferRemoteOverLocalNetwork,
            hasTailscaleSignIn: tailnetSettings.hasStoredSignIn,
            isActive: { [weak self] in
                await MainActor.run {
                    self?.activeSessionToken == token && self?.activeConnectToken == token
                }
            },
            onDial: { [weak self] route in
                await MainActor.run { self?.noteDial(over: route, token: token) }
            }
        )
        let dialTask = Task<(sas: String, route: TransportRoute), Error> {
            try await dialer.dialInitialConnection(context: context)
        }
        activeConnectDialTask = dialTask
        defer {
            if activeConnectToken == token {
                activeConnectDialTask = nil
            }
        }
        do {
            let dialed = try await dialTask.value
            await request.transport.dials.end()
            return dialed
        } catch {
            await request.transport.dials.end()
            throw error
        }
    }
}
