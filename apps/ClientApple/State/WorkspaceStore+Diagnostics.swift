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

struct ConnectionCheckRuntime {
    var generation: UInt64 = 0
    var task: Task<Void, Never>?
}

extension WorkspaceStore {
    func ways(to mac: PairedHostRecord, isStalled: Bool = false) -> MacWays {
        let isAsked = diagnosticHost?.publicKeyHex == mac.publicKeyHex
        let results = isAsked && hasNetwork ? diagnosticResults : []
        let routes = mac.parsedRoutes
        let asked: WaysCheck = isRunningConnectionCheck ? .running : .ended
        return MacWays(MacWaysFacts(
            hostName: mac.hostName,
            addresses: routes.map { route in
                WayAddress(
                    route: route,
                    status: results.first { $0.route == route }?.status,
                    unixSecondsAdded: mac.timeAdded(of: route)
                )
            },
            nearby: results.first { $0.route.isLocalNetwork && !routes.contains($0.route) }?.status,
            reach: tailnetReach(for: mac),
            isStalled: isStalled,
            inUse: isInSession(with: mac) ? activeTransportRoute.map { MacWay($0) } : nil,
            state: macState(of: mac),
            network: lastNetworkPathSnapshot?.kind,
            check: isAsked ? asked : .notYet
        ))
    }

    func wayCheckReason(of mac: PairedHostRecord, isPageOpen: Bool) -> WayCheckReason {
        let isTailscaleRunning = if case .running = tailnetNodeState { true } else { false }
        return WayCheckReason(
            endpoints: mac.endpoints,
            network: lastNetworkPathSnapshot,
            isTailscaleRunning: isTailscaleRunning,
            isActive: isSceneActive,
            isPageOpen: isPageOpen,
            isAsleep: isKnownAsleep(mac)
        )
    }

    func checkWays(of mac: PairedHostRecord, for reason: WayCheckReason) async {
        if reason.isAsleep, diagnosticHost?.publicKeyHex == mac.publicKeyHex {
            cancelConnectionCheck()
            diagnosticHost = nil
            diagnosticResults = []
        }
        guard reason.isDue, quickSleepHolds[mac.publicKeyHex] == nil else {
            return
        }
        await runConnectionCheck(for: mac)
    }

    func showInWays(_ results: [RouteDiagnosticResult], of host: PairedHostRecord) {
        guard !isRunningConnectionCheck, diagnosticHost?.publicKeyHex == host.publicKeyHex else {
            return
        }
        let routes = results.map(\.route)
        diagnosticResults = results + diagnosticResults.filter { !routes.contains($0.route) }
    }

    func runConnectionCheck(
        for host: PairedHostRecord,
        timeoutSeconds: TimeInterval = 5.0,
        onAssignedGeneration: ((UInt64) -> Void)? = nil
    ) async {
        guard !Task.isCancelled else {
            return
        }
        connectionCheck.task?.cancel()
        connectionCheck.generation &+= 1
        let generation = connectionCheck.generation
        onAssignedGeneration?(generation)
        diagnosticHost = host
        diagnosticResults = []
        isRunningConnectionCheck = true

        let network = lastNetworkPathSnapshot
        let seenBefore = seen(host)
        let dials = makeTailnetDials()
        let engine: ConnectionCheckEngine
        let hostKey: NoisePublicKey
        do {
            engine = try makeConnectionCheckEngine(dials: dials)
            hostKey = try host.noisePublicKey()
        } catch {
            if connectionCheck.generation == generation {
                isRunningConnectionCheck = false
                noteSupportDetail(error)
            }
            return
        }

        let task = Task { @MainActor [weak self] in
            await self?.askEachWay(to: host, generation: generation) { route in
                await engine.diagnoseRoute(route, hostPublicKey: hostKey, timeoutSeconds: timeoutSeconds)
            }
            await dials.end()
            guard let self,
                  !Task.isCancelled,
                  self.connectionCheck.generation == generation
            else {
                return
            }
            let results = self.diagnosticResults
            if let failure = results.last, !results.contains(where: \.status.isReachable) {
                self.noteSupportDetail(failure.status)
            }
            if self.lastNetworkPathSnapshot == network, self.quickSleepHolds[host.publicKeyHex] == nil {
                self.note(MacProbe(results), of: host, seenBefore: seenBefore)
            }
            self.isRunningConnectionCheck = false
        }
        connectionCheck.task = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelConnectionCheck(generation: generation)
            }
        }
    }

    private func askEachWay(
        to host: PairedHostRecord,
        generation: UInt64,
        ask: @escaping @Sendable (TransportRoute) async -> RouteDiagnosticResult
    ) async {
        await withTaskGroup(of: (Int, RouteDiagnosticResult?).self) { group in
            group.addTask { await (-1, self.nearbyResult(of: host)) }
            for (index, route) in host.parsedRoutes.enumerated() {
                group.addTask { await (index, ask(route)) }
            }
            var found: [Int: RouteDiagnosticResult] = [:]
            for await (index, result) in group where connectionCheck.generation == generation {
                found[index] = result
                diagnosticResults = found.sorted { $0.key < $1.key }.map(\.value)
            }
        }
    }

    func cancelConnectionCheck(
        generation expectedGeneration: UInt64? = nil,
        forHostPublicKeyHex expectedHostPublicKeyHex: String? = nil
    ) {
        if let expectedGeneration, connectionCheck.generation != expectedGeneration {
            return
        }
        if let expectedHostPublicKeyHex,
           diagnosticHost?.publicKeyHex != expectedHostPublicKeyHex {
            return
        }
        connectionCheck.generation &+= 1
        connectionCheck.task?.cancel()
        connectionCheck.task = nil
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
        transport: TailnetPathTransportSession,
        token: UUID,
        startedWithNetwork: Bool
    ) async -> Bool {
        let hadNetwork = startedWithNetwork && hasNetwork
        await transport.dials.end()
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
            guard (hadNetwork && hasNetwork) || end.isAnswer else {
                beginAutomaticFailover(for: record, waitsForThePerson: !isSceneActive)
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
        let dialed = try await dialTask.value
        await request.transport.dials.end()
        return dialed
    }
}
