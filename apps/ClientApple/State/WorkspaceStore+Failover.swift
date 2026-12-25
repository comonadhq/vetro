import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

extension WorkspaceStore {
    func makeRouteDialer(dials: TailnetDialScope) -> ClientRouteDialer {
        let authStore = cloudflareAuthStore
        let transportFactory = transportFactory
        return ClientRouteDialer(
            clientDeviceName: clientDeviceName,
            transportFactory: { TailnetPathTransportSession(base: transportFactory($0), dials: dials) },
            connectionCheckProber: connectionCheckProber,
            dualWSSCheckProber: dualWSSCheckProber,
            bonjourCheckProber: bonjourCheckProber,
            dualWSSEndpointResolver: dualWSSEndpointResolver,
            hostAddressResolver: hostAddressResolver,
            tailnetDialEndpoint: { await dials.dialEndpoint(for: $0) },
            cloudflareAuthProvider: { route in
                if case let .cloudflareNamedTunnel(hostname) = route {
                    return await authStore.auth(forHostname: hostname)
                }
                return .none
            },
            localProtocolFeatures: localProtocolFeatures
        )
    }

    func startNetworkPathMonitoring() {
        guard networkPathTask == nil, let monitor = networkPathMonitor else { return }
        let stream = monitor.updates()
        networkPathTask = Task { @MainActor [weak self] in
            for await snapshot in stream {
                guard !Task.isCancelled, let self else { return }
                await self.handleNetworkPathChange(snapshot)
            }
        }
    }

    func stopNetworkPathMonitoring() {
        networkPathTask?.cancel()
        networkPathTask = nil
    }

    func cancelFailover() {
        failoverGeneration &+= 1
        failoverTask?.cancel()
        failoverTask = nil
        failoverTargetHost = nil
        pendingHostUpdateReconnect = nil
        failoverStatus = .idle
        if case .reconnecting = connectionState {
            connectionState = .disconnected
        }
    }

    func invalidateFailoverForLock() {
        cancelFailover()
    }

    func handleNetworkPathChange(_ next: NetworkPathSnapshot) async {
        let previous = lastNetworkPathSnapshot
        lastNetworkPathSnapshot = next

        if connectionState.isConnected,
           let route = activeTransportRoute {
            if route.isLocalNetwork, !next.isSatisfied || !next.hasLocalNetworkInterface {
                await triggerLANLossFailover(pathSnapshot: next)
            }
            return
        }

        guard let target = failoverTargetHost, previous != next else {
            return
        }
        guard !faceIDLockController.shouldBlockVideoFrames,
              pairedHosts.contains(where: { $0.publicKeyHex == target.publicKeyHex })
        else {
            cancelFailover()
            return
        }
        if !next.isSatisfied {
            failoverGeneration &+= 1
            failoverTask?.cancel()
            failoverTask = nil
            failoverStatus = .waitingForNetwork(hostName: target.hostName, detail: "Waiting for network connection.")
            if case .reconnecting = connectionState {
                connectionState = .disconnected
            }
            return
        }
        launchFailoverTask(for: target, reason: "Network path changed")
    }

    func beginAutomaticFailover(for record: PairedHostRecord, reason: LocalizedStringResource?) {
        guard !faceIDLockController.shouldBlockVideoFrames,
              pairedHosts.contains(where: { $0.publicKeyHex == record.publicKeyHex })
        else {
            cancelFailover()
            return
        }
        failoverTargetHost = record
        if let snapshot = lastNetworkPathSnapshot, !snapshot.isSatisfied {
            failoverGeneration &+= 1
            failoverTask?.cancel()
            failoverTask = nil
            failoverStatus = .waitingForNetwork(hostName: record.hostName, detail: "Waiting for network connection.")
            connectionState = .disconnected
            return
        }
        launchFailoverTask(for: record, reason: reason)
    }

    func failOverFromTailnetNodeLoss() async {
        guard connectionState.isConnected, case .tailnet = activeTransportRoute else { return }
        await failOverFromActiveSession(
            dropReason: "The tailnet connection of this device ended",
            failoverReason: "The tailnet connection of this device ended"
        )
    }

    private func triggerLANLossFailover(pathSnapshot: NetworkPathSnapshot) async {
        await failOverFromActiveSession(
            dropReason: pathSnapshot.isSatisfied ? "Wi-Fi connection lost" : "Network unavailable",
            failoverReason: "Wi-Fi connection lost"
        )
    }

    private func failOverFromActiveSession(
        dropReason: LocalizedStringResource,
        failoverReason: LocalizedStringResource
    ) async {
        guard let activeKey = activeConnectedHostPublicKeyHex,
              let record = pairedHosts.first(where: { $0.publicKeyHex == activeKey })
        else {
            return
        }
        let token = activeSessionToken
        let suppressAutoFailoverForSleep = productivity.suppressAutoFailoverForSleepToken == token
        let expectedGeneration = failoverGeneration
        noteSessionEnd(suppressAutoFailoverForSleep ? .macSleeps : .lost)
        await tearDownDroppedSession(
            reason: dropReason,
            token: token,
            allowAutoFailover: false
        )
        guard !suppressAutoFailoverForSleep,
              failoverGeneration == expectedGeneration,
              activeConnectToken == nil,
              !connectionState.isConnected
        else {
            return
        }
        beginAutomaticFailover(for: record, reason: failoverReason)
    }

    private func launchFailoverTask(for record: PairedHostRecord, reason: LocalizedStringResource?) {
        failoverGeneration &+= 1
        let generation = failoverGeneration
        failoverTask?.cancel()
        failoverTargetHost = record
        let maxCycles = activeFailoverMaxCycles
        failoverStatus = failoverStatusForCycle(
            hostName: record.hostName,
            activeRoute: nil,
            cycle: 1,
            maxCycles: maxCycles
        )
        connectionState = .reconnecting(hostName: record.hostName)
        lastErrorMessage = reason
        guard quickSleepHolds[record.publicKeyHex] == nil else {
            failoverTask = nil
            return
        }

        failoverTask = Task { @MainActor [weak self] in
            await self?.runFailoverLoop(for: record, generation: generation)
        }
    }

    private func makeFailoverPlanner(for record: PairedHostRecord) -> FailoverPlanner? {
        try? FailoverPlanner(
            routes: plannerSeedRoutes(for: record),
            baseBackoffMs: UInt64(max(0, failoverConfig.baseBackoffSeconds * 1000)),
            maxBackoffMs: UInt64(max(0, failoverConfig.maxBackoffSeconds * 1000)),
            maxCycles: activeFailoverMaxCycles
        )
    }

    private func runFailoverLoop(for record: PairedHostRecord, generation: UInt64) async {
        guard await hasPlanToStart() else {
            return
        }
        guard let identity = try? identityStore.loadOrCreateStaticKey(),
              let hostKey = try? record.noisePublicKey()
        else {
            finishFailoverFailure(
                generation: generation,
                detail: "Missing client identity or host key.",
                keepTarget: false
            )
            return
        }
        guard var planner = makeFailoverPlanner(for: record) else {
            exhaustFailover(for: record, generation: generation, problem: ConnectionProblem.noAddress)
            return
        }
        var cycleNumber = 0
        var problem = ConnectionProblem.network
        while !Task.isCancelled, isFailoverGenerationValid(generation, hostPublicKeyHex: record.publicKeyHex) {
            let cycle: FailoverCycle
            do {
                cycle = try planner.nextCycle()
            } catch {
                exhaustFailover(for: record, generation: generation, problem: problem)
                return
            }
            cycleNumber += 1
            guard await waitFailoverBackoffIfNeeded(
                cycle.cycleDelayMs,
                hostName: record.hostName,
                cycleNumber: cycleNumber,
                generation: generation,
                hostPublicKeyHex: record.publicKeyHex
            ) else {
                return
            }
            let latestRecord = pairedHosts.first { $0.publicKeyHex == record.publicKeyHex } ?? record
            let cycleContext = makeFailoverCycleContext(
                identityKey: identity.key,
                record: latestRecord,
                hostKey: hostKey,
                cycleNumber: cycleNumber,
                generation: generation
            )
            let dials = makeTailnetDials()
            let outcome = await makeRouteDialer(dials: dials).runFailoverCycle(context: cycleContext)
            await dials.end()
            if case let .failed(error?) = outcome {
                problem = ConnectionProblem.text(of: error)
            }
            if await !handleFailoverCycleOutcome(outcome, record: latestRecord, generation: generation) {
                return
            }
        }
    }

    private func plannerSeedRoutes(for record: PairedHostRecord) -> [TransportRoute] {
        var routes = record.parsedRoutes
        let fingerprint = String(record.publicKeyHex.prefix(16))
        if let discovered = discoveredHosts.first(where: { $0.hostPublicKeyFingerprint == fingerprint }) {
            routes.insert(.localNetwork(host: discovered.serviceName, port: discovered.port), at: 0)
        }
        return routes
    }

    private func waitFailoverBackoffIfNeeded(
        _ backoffMs: UInt64,
        hostName: String,
        cycleNumber: Int,
        generation: UInt64,
        hostPublicKeyHex: String
    ) async -> Bool {
        if backoffMs > 0 {
            failoverStatus = failoverStatusForCycle(
                hostName: hostName,
                activeRoute: nil,
                cycle: cycleNumber,
                maxCycles: activeFailoverMaxCycles
            )
            do { try await failoverConfig.sleeper(.milliseconds(Int64(backoffMs))) } catch { return false }
        }
        return isFailoverGenerationValid(generation, hostPublicKeyHex: hostPublicKeyHex)
    }

    private func makeFailoverCycleContext(
        identityKey: NoisePrivateKey,
        record: PairedHostRecord,
        hostKey: NoisePublicKey,
        cycleNumber: Int,
        generation: UInt64
    ) -> FailoverCycleContext {
        FailoverCycleContext(
            identityKey: identityKey,
            record: record,
            hostKey: hostKey,
            discoveredHosts: discoveredHosts,
            config: failoverConfig,
            hasTailscaleSignIn: tailnetSettings.hasStoredSignIn,
            isValid: { [weak self] in
                await MainActor.run {
                    self?.isFailoverGenerationValid(generation, hostPublicKeyHex: record.publicKeyHex) ?? false
                }
            },
            onAttemptingRoute: { [weak self] route in
                await MainActor.run {
                    guard let self, self.failoverGeneration == generation else { return }
                    self.failoverStatus = self.failoverStatusForCycle(
                        hostName: record.hostName,
                        activeRoute: route,
                        cycle: cycleNumber,
                        maxCycles: self.activeFailoverMaxCycles
                    )
                }
            }
        )
    }

    private func handleFailoverCycleOutcome(
        _ outcome: FailoverCycleOutcome,
        record: PairedHostRecord,
        generation: UInt64
    ) async -> Bool {
        guard isFailoverGenerationValid(generation, hostPublicKeyHex: record.publicKeyHex) else {
            if case let .connected(session) = outcome {
                await session.transport.close()
            }
            return false
        }
        switch outcome {
        case let .connected(session):
            await installFailoverSession(session, record: record, generation: generation)
            return false
        case .noEligibleRoutes:
            exhaustFailover(for: record, generation: generation, problem: ConnectionProblem.noAddress)
            return false
        case let .hostWideRejected(error):
            noteSupportDetail(error)
            finishFailoverFailure(
                generation: generation,
                detail: ConnectionProblem.text(of: error),
                keepTarget: false
            )
            return false
        case let .incompatibleProtocolVersion(version):
            finishFailoverFailure(
                generation: generation,
                detail: unsupportedProtocolVersionMessage(version),
                keepTarget: false
            )
            return false
        case let .revoked(reason):
            finishFailoverFailure(generation: generation, detail: reason.clientMessage, keepTarget: false)
            return false
        case .cancelled:
            return false
        case let .failed(error):
            if pendingHostUpdateReconnect == nil, let error {
                showProblem(ConnectionProblem.text(of: error), causedBy: error)
            }
            return true
        }
    }

    private func installFailoverSession(
        _ session: EstablishedFailoverSession,
        record: PairedHostRecord,
        generation: UInt64
    ) async {
        let persisted = await (try? hostStore.updateLastConnected(
            publicKeyHex: record.publicKeyHex,
            unixSeconds: clock()
        )) ?? false
        await loadPairedHosts()
        guard persisted,
              isFailoverGenerationValid(generation, hostPublicKeyHex: record.publicKeyHex)
        else {
            await session.transport.close()
            if !persisted {
                finishFailoverFailure(
                    generation: generation,
                    detail: "Failed to save host connection state.",
                    keepTarget: false
                )
            }
            return
        }
        applyInstalledFailoverState(session, record: record, generation: generation)
    }

    private func applyInstalledFailoverState(
        _ session: EstablishedFailoverSession,
        record: PairedHostRecord,
        generation: UInt64
    ) {
        let nextMachine: SessionStateMachine
        do {
            nextMachine = try makeNegotiatedFailoverStateMachine(peerID: record.publicKeyHex, welcome: session.welcome)
        } catch {
            Task { await session.transport.close() }
            let detail: LocalizedStringResource = "Protocol error: \(String(describing: error))"
            finishFailoverFailure(generation: generation, detail: detail, keepTarget: false)
            return
        }
        let token = UUID()
        failoverGeneration &+= 1
        failoverTask = nil
        failoverTargetHost = nil
        failoverStatus = .idle

        sessionStateMachine = nextMachine
        activeSessionToken = token
        activeTransport = session.transport
        activeConnectedHostPublicKeyHex = record.publicKeyHex
        activeTransportRoute = session.route
        activeShortAuthenticationString = session.sas
        activeDisplayID = session.welcome.displays.first?.id
        screenState.reportedBlock = nil
        dispatchedHeldScancodes.removeAll()
        dispatchedHeldButtons.removeAll()
        lastDispatchedSurfaceRevision = nil
        videoRenderer.resetForNewSession()
        isResponderFocused = true
        if isWorkspaceFocused {
            keyboardForwarder.resumeForwarding()
        } else {
            _ = keyboardForwarder.pauseAndReleaseAll(reason: isModalPresented ? .modalPresented : .sceneInactive)
        }
        let resolvedHostName = session.welcome.hostName.isEmpty ? record.hostName : session.welcome.hostName
        connectionState = .connected(
            hostName: resolvedHostName,
            displays: session.welcome.displays,
            hostInputEnabled: session.welcome.inputEnabled
        )
        recordWidgetHostPowerState(forHostPublicKeyHex: record.publicKeyHex, powerState: .awake)
        lastErrorMessage = nil
        supportDetail = nil
        armPostHostUpdateVerification(resolvedHostName: resolvedHostName, token: token)
        receiveLoopTask = Task { @MainActor [weak self] in
            await self?.runReceiveLoop(
                transport: session.transport,
                token: token,
                hostName: resolvedHostName,
                framesBeforeWelcome: session.framesBeforeWelcome
            )
        }
        loadDeviceDisplayChoice()
        Task { @MainActor [weak self] in
            await self?.sendInitialProductivityStateOnWelcome()
            await self?.askForOneResourceSample()
        }
    }

    private func exhaustFailover(
        for record: PairedHostRecord,
        generation: UInt64,
        problem: LocalizedStringResource
    ) {
        guard failoverGeneration == generation else { return }
        let detail = consumePostHostUpdateExhaustionDetail(defaultDetail: problem)
        failoverTask = nil
        failoverStatus = .exhausted(hostName: record.hostName, detail: detail)
        connectionState = .failed(detail)
        lastErrorMessage = detail
    }

    private func finishFailoverFailure(generation: UInt64, detail: LocalizedStringResource, keepTarget: Bool) {
        guard failoverGeneration == generation else { return }
        failoverTask = nil
        if !keepTarget {
            failoverTargetHost = nil
        }
        pendingHostUpdateReconnect = nil
        failoverStatus = .idle
        connectionState = .failed(detail)
        lastErrorMessage = detail
    }

    private func isFailoverGenerationValid(_ generation: UInt64, hostPublicKeyHex: String) -> Bool {
        failoverGeneration == generation
            && operationState == .idle
            && !connectionState.isConnected
            && !faceIDLockController.shouldBlockVideoFrames
            && pairedHosts.contains { $0.publicKeyHex == hostPublicKeyHex }
    }
}
