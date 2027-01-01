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
            localProtocolFeatures: localProtocolFeatures,
            waitForTailscale: { [clientTailnet, hasSignIn = tailnetSettings.hasStoredSignIn] in
                if hasSignIn {
                    _ = await clientTailnet?.waitUntilRunning()
                }
            }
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
        productivity.droppedVisit = nil
        if !connectionState.isConnected {
            dropWantedPlace(of: activeSessionToken)
        }
        failoverStatus = .idle
        if case .reconnecting = connectionState {
            connectionState = .disconnected
        }
        releasePlace()
    }

    func handleNetworkPathChange(_ next: NetworkPathSnapshot) async {
        let previous = lastNetworkPathSnapshot
        lastNetworkPathSnapshot = next
        forgetAnswers(of: previous, on: next)

        if connectionState.isConnected,
           let route = activeTransportRoute {
            if route.isLocalNetwork, !next.isSatisfied || !next.hasLocalNetworkInterface {
                await failOverFromActiveSession()
            }
            return
        }

        guard let target = failoverTargetHost, previous != next else {
            return
        }
        guard !faceIDLockController.shouldBlockVideoFrames,
              failoverStatus != .exhausted || endedSession.map(triesAgain) == true,
              pairedHosts.contains(where: { $0.publicKeyHex == target.publicKeyHex })
        else {
            cancelFailover()
            return
        }
        let waitsForThePerson = !isSceneActive && !returnsToAVisit
        if !next.isSatisfied || waitsForThePerson {
            guard next.isSatisfied || failoverStatus != .exhausted else {
                return
            }
            failoverGeneration &+= 1
            failoverTask?.cancel()
            failoverTask = nil
            failoverStatus = .waitingForNetwork(hostName: target.hostName)
            lastErrorMessage = nil
            if case .reconnecting = connectionState {
                connectionState = .disconnected
            }
            return
        }
        launchFailoverTask(for: target)
    }

    func startWaitingFirstDial() {
        guard let target = failoverTargetHost, !returnsToAVisit, failoverStatus.isWaitingForNetwork, hasNetwork else {
            return
        }
        beginAutomaticFailover(for: target)
    }

    func beginAutomaticFailover(for record: PairedHostRecord, waitsForThePerson: Bool = false) {
        guard pairedHosts.contains(where: { $0.publicKeyHex == record.publicKeyHex }) else {
            cancelFailover()
            return
        }
        guard !faceIDLockController.shouldBlockVideoFrames else {
            cancelFailover()
            showSessionEnd(.networkFailed, of: record)
            return
        }
        failoverTargetHost = record
        if waitsForThePerson || !hasNetwork {
            failoverGeneration &+= 1
            failoverTask?.cancel()
            failoverTask = nil
            failoverStatus = .waitingForNetwork(hostName: record.hostName)
            lastErrorMessage = nil
            connectionState = .disconnected
            return
        }
        launchFailoverTask(for: record)
    }

    func failOverFromTailnetNodeLoss() async {
        guard connectionState.isConnected, case .tailnet = activeTransportRoute else { return }
        await failOverFromActiveSession()
    }

    private func failOverFromActiveSession() async {
        guard pairedHosts.contains(where: { $0.publicKeyHex == activeConnectedHostPublicKeyHex }) else {
            return
        }
        await tearDownDroppedSession(end: .networkFailed, token: activeSessionToken, allowAutoFailover: true)
    }

    private func launchFailoverTask(for record: PairedHostRecord) {
        failoverGeneration &+= 1
        let generation = failoverGeneration
        failoverTask?.cancel()
        failoverTargetHost = record
        if !isSceneActive, returnsToAVisit {
            start.openMac = record.publicKeyHex
        }
        let maxCycles = activeFailoverMaxCycles
        failoverStatus = failoverStatusForCycle(
            hostName: record.hostName,
            activeRoute: nil,
            cycle: 1,
            maxCycles: maxCycles
        )
        connectionState = .reconnecting(hostName: record.hostName)
        lastErrorMessage = nil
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
            endFailover(.deviceDataUnavailable, of: record, generation: generation)
            return
        }
        guard var planner = makeFailoverPlanner(for: record) else {
            exhaustFailover(for: record, generation: generation, end: .notConnected(.noAddress))
            return
        }
        var cycleNumber = 0
        var lastEnd = SessionEnd.networkFailed
        while !Task.isCancelled, isFailoverGenerationValid(generation, hostPublicKeyHex: record.publicKeyHex) {
            let cycle: FailoverCycle
            do {
                cycle = try planner.nextCycle()
            } catch {
                exhaustFailover(for: record, generation: generation, end: lastEnd)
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
            if case let .failed(error?) = outcome, let failure = FailedConnection(error) {
                lastEnd = .notConnected(failure)
            }
            if await !handleFailoverCycleOutcome(outcome, record: latestRecord, generation: generation) {
                return
            }
        }
    }

    private func plannerSeedRoutes(for record: PairedHostRecord) -> [TransportRoute] {
        var routes = record.parsedRoutes
        if let discovered = record.discovered(in: discoveredHosts) {
            routes.insert(discovered.route, at: 0)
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
            exhaustFailover(for: record, generation: generation, end: .notConnected(.noAddress))
            return false
        case let .hostWideRejected(error):
            noteSupportDetail(error)
            endFailover(SessionEnd(ConnectionCheckEngine.status(of: error)), of: record, generation: generation)
            return false
        case let .incompatibleProtocolVersion(version):
            noteSupportDetail(ProtocolError.unsupportedProtocolVersion(version))
            endFailover(.unreadableAnswer, of: record, generation: generation)
            return false
        case let .revoked(reason):
            endFailover(SessionEnd(reason), of: record, generation: generation)
            return false
        case .cancelled:
            return false
        case let .failed(error):
            if pendingHostUpdateReconnect == nil, let error {
                noteSupportDetail(error)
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
                endFailover(.deviceDataUnavailable, of: record, generation: generation)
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
            noteSupportDetail(error)
            endFailover(.unreadableAnswer, of: record, generation: generation)
            return
        }
        let token = UUID()
        failoverGeneration &+= 1
        failoverTask = nil
        failoverTargetHost = nil
        failoverStatus = .idle

        sessionStateMachine = nextMachine
        moveWantedPlace(from: activeSessionToken, to: token)
        activeSessionToken = token
        activeTransport = session.transport
        activeConnectedHostPublicKeyHex = record.publicKeyHex
        activeTransportRoute = session.route
        activeShortAuthenticationString = session.sas
        activeDisplayID = session.welcome.displays.first?.id
        resetMacHandoff()
        resetDispatchedInputTracking()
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
        leaveEarlierMac()
        let isSameVisit = returnToDroppedVisit()
        settlePlace()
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
        loadSetupOfTheMac(keepsView: isSameVisit)
        Task { @MainActor [weak self] in await self?.sendFirstMessages(token: token) }
    }

    private func sendFirstMessages(token: UUID) async {
        await sendInitialProductivityStateOnWelcome()
        guard activeSessionToken == token else {
            return
        }
        await openWantedPlace(token: token)
        await askForOneResourceSample()
    }

    func makeNegotiatedFailoverStateMachine(
        peerID: String,
        welcome: FailoverWelcomePayload
    ) throws(ProtocolError) -> SessionStateMachine {
        var nextMachine = SessionStateMachine(
            role: .client,
            requiresNegotiation: false,
            localFeatures: localProtocolFeatures
        )
        try nextMachine.completeHandshake(peerID: peerID, inputEnabled: welcome.inputEnabled)
        let payload = try ControlMessage.welcome(
            WelcomePayload(
                protocolVersion: ControlMessage.currentProtocolVersion,
                hostName: welcome.hostName,
                displays: welcome.displays,
                inputEnabled: welcome.inputEnabled,
                features: welcome.features
            )
        ).encode()
        _ = try nextMachine.handleIncomingFrame(WireFrame(channel: .control, payload: payload))
        return nextMachine
    }

    private func exhaustFailover(for record: PairedHostRecord, generation: UInt64, end lastEnd: SessionEnd) {
        guard failoverGeneration == generation else { return }
        let end = pendingHostUpdateReconnect == nil ? lastEnd : .updateNotFinished
        pendingHostUpdateReconnect = nil
        failoverTask = nil
        if tailnetPresence == .background {
            cancelFailover()
        } else {
            failoverStatus = .exhausted
        }
        if !isSceneActive {
            forgetLeftOpenMac(record.publicKeyHex)
        }
        releasePlace()
        connectionState = .failed(end.message(macName: record.hostName))
        showSessionEnd(end, of: record)
    }

    private func endFailover(_ end: SessionEnd, of record: PairedHostRecord, generation: UInt64) {
        guard failoverGeneration == generation else { return }
        failoverTask = nil
        failoverTargetHost = nil
        pendingHostUpdateReconnect = nil
        failoverStatus = .idle
        if !isSceneActive {
            forgetLeftOpenMac(record.publicKeyHex)
        }
        releasePlace()
        connectionState = .failed(end.message(macName: record.hostName))
        showSessionEnd(end, of: record)
    }

    private func isFailoverGenerationValid(_ generation: UInt64, hostPublicKeyHex: String) -> Bool {
        failoverGeneration == generation
            && operationState == .idle
            && !connectionState.isConnected
            && !faceIDLockController.shouldBlockVideoFrames
            && pairedHosts.contains { $0.publicKeyHex == hostPublicKeyHex }
    }
}
