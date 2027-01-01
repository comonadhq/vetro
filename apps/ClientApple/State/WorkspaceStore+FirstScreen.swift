import AVFoundation
import CoreProtocol
import Foundation
import NetworkAdapters
import TransportCore

struct MacCheckReason: Equatable {
    let macs: [String]
    let isActive: Bool
    let network: NetworkPathSnapshot?
    let nearby: [String]
    let isTailnetRunning: Bool
    let waitingForRoute: [String]
    let isFree: Bool
}

struct MacSeen: Equatable {
    let factAt: Int64?
    let misses: Int?
}

enum MacLastWord: Equatable {
    case closed
    case macSleeps
    case lost
}

struct FirstScreenRuntime {
    var facts: [String: MacFact] = [:]
    var missedChecks: [String: MissedMacChecks] = [:]
    var sessionEnds: [String: Int64] = [:]
    var routes: [String: ConfirmedRoute] = [:]
    var checking: [String: UUID] = [:]
    var localAnswers: [String: Int64] = [:]
    var unconfirmed: Set<String> = []
    var refusals: Set<String> = []
    var endedSessionToken: UUID?
    var windows: [String: RecentWindows] = [:]
    var windowIcons = WindowIcons()
    var macIcons = MacIcons()
    var wanted: WantedPlace?
    var arrived: VetroFunction?
    var hasSidebar = false
    var chosenMac: String?
    var sample: SampleVisit?
    var hasTriedSample = false
    var icons: [String: MacDeviceKind] = [:]
    var isCameraQuestionDue: @MainActor () -> Bool = {
        AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
    }

    var windowsPause = Duration.seconds(1)
    var longestArrival = HeldPlace.longestArrival
    var windowsLife = Duration.seconds(RecentWindows.freshSeconds)
    var windowsTask: Task<Void, Never>?
    var now: Int64 = 0
}

extension WorkspaceStore {
    func macState(of host: PairedHostRecord) -> MacState {
        guard hasNetwork else {
            return .missed(.noNetwork)
        }
        let state = MacState.of(
            fact: firstScreen.facts[host.publicKeyHex],
            missed: firstScreen.missedChecks[host.publicKeyHex],
            isRouteStarting: isTailnetStarting(for: host),
            now: firstScreen.now
        )
        guard case let .missed(reason) = state else {
            return state
        }
        return .missed(reason.named(isOnlyLocal: host.isOnlyLocal, network: lastNetworkPathSnapshot?.kind))
    }

    func orderedMacs(inGroupID groupID: String?) -> [PairedHostRecord] {
        let macs = hosts(inGroupID: groupID)
        return MacOrder.sorted(
            macs,
            waiting: Set(macs.filter { tailnetReach(for: $0) == .awaitingApproval }.map(\.publicKeyHex)),
            sessionEnds: firstScreen.sessionEnds,
            now: firstScreen.now
        )
    }

    var macCheckReason: MacCheckReason {
        let isTailnetRunning = if case .running = tailnetNodeState { true } else { false }
        return MacCheckReason(
            macs: pairedHosts.map(\.publicKeyHex),
            isActive: isSceneActive,
            network: lastNetworkPathSnapshot,
            nearby: discoveredHosts.map(\.serviceName).sorted(),
            isTailnetRunning: isTailnetRunning,
            waitingForRoute: pairedHosts.filter(isTailnetStarting).map(\.publicKeyHex),
            isFree: isFreeToCheck
        )
    }

    var hasNetwork: Bool {
        lastNetworkPathSnapshot?.isSatisfied != false
    }

    private var isFreeToCheck: Bool {
        operationState == .idle && !connectionState.isConnected && !connectionState.isReconnecting
    }

    func followMacs() async {
        if isFreeToCheck {
            makeEachCheckDue()
        }
        while !Task.isCancelled, isSceneActive {
            await checkMacs()
            try? await Task.sleep(for: .seconds(30))
        }
    }

    func makeEachCheckDue() {
        firstScreen.missedChecks = firstScreen.missedChecks.filter { away.askedNow.contains($0.key) }
            .mapValues { MissedMacChecks(count: 1, reason: $0.reason, atUnixSeconds: 0) }
    }

    func checkMacsAgain() async {
        await checkMacs(each: true)
    }

    func checkMacsAfterSignIn(to hostname: String) {
        let signedIn = CloudflareAuthStore.normalizeHostname(hostname)
        for host in pairedHosts where host.cloudflareNamedHostnames.contains(signedIn) {
            closeCard(of: .signInNeeded, forMac: host.publicKeyHex)
            closeCard(of: .deniedByCloudflare, forMac: host.publicKeyHex)
        }
        firstScreen.missedChecks = [:]
        Task { await checkMacs() }
    }

    func checkMacs(each: Bool = false) async {
        firstScreen.now = clock()
        forgetOldWindows()
        guard isFreeToCheck else {
            return
        }
        await withTaskGroup(of: Void.self) { group in
            for host in pairedHosts where quickSleepHolds[host.publicKeyHex] == nil
                && (each || needsCheck(host) || isUnconfirmed(host)) {
                group.addTask { await self.check(host) }
            }
        }
    }

    private func needsCheck(_ host: PairedHostRecord) -> Bool {
        MacState.needsCheck(
            fact: firstScreen.facts[host.publicKeyHex],
            missed: firstScreen.missedChecks[host.publicKeyHex],
            now: firstScreen.now
        )
    }

    private func isUnconfirmed(_ host: PairedHostRecord) -> Bool {
        firstScreen.unconfirmed.contains(host.publicKeyHex) && !isKnownAsleep(host)
    }

    func forgetAnswers(of previous: NetworkPathSnapshot?, on next: NetworkPathSnapshot) {
        guard let previous, previous != next,
              previous.gatewayIdentifiers.isDisjoint(with: next.gatewayIdentifiers)
        else {
            return
        }
        away.askedNow = []
        firstScreen.unconfirmed.formUnion(firstScreen.routes.keys)
        firstScreen.routes = [:]
        firstScreen.checking = [:]
        firstScreen.unconfirmed.formUnion(firstScreen.localAnswers.keys)
        firstScreen.localAnswers = [:]
    }

    func seen(_ host: PairedHostRecord) -> MacSeen {
        MacSeen(
            factAt: firstScreen.facts[host.publicKeyHex]?.atUnixSeconds,
            misses: firstScreen.missedChecks[host.publicKeyHex]?.count
        )
    }

    private func check(_ host: PairedHostRecord) async {
        let key = host.publicKeyHex
        let before = seen(host)
        let check = UUID()
        firstScreen.checking[key] = check
        let reply = await answer(of: host)
        guard firstScreen.checking[key] == check else { return }
        firstScreen.checking[key] = nil
        if !Task.isCancelled {
            note(reply, of: host, seenBefore: before)
        }
    }

    func note(_ probe: MacProbe, of host: PairedHostRecord, seenBefore before: MacSeen) {
        let key = host.publicKeyHex
        guard hasNetwork, isFreeToCheck,
              let current = pairedHosts.first(where: { $0.publicKeyHex == key }),
              current.endpoints == host.endpoints, current.stableNodeID == host.stableNodeID
        else { return }
        showInWays(probe.results, of: host)
        let now = seen(host)
        guard probe.answer == .awake || now.misses == before.misses else { return }
        let isOld = now.factAt != before.factAt
        noteLocalAnswer(probe.isLocal, of: key, isOld: isOld)
        noteAnswer(probe.answer, of: key, isOld: isOld)
        if !isOld {
            firstScreen.routes[key] = probe.reachable.map {
                ConfirmedRoute(route: $0, at: clock(), host: host)
            }
        }
    }

    private func noteLocalAnswer(_ isLocal: Bool, of key: String, isOld: Bool) {
        firstScreen.unconfirmed.remove(key)
        if isLocal {
            firstScreen.localAnswers[key] = clock()
        } else if !isOld {
            firstScreen.localAnswers[key] = nil
        }
    }

    func noteAnswer(_ answer: MacAnswer, of key: String, isOld: Bool) {
        let now = clock()
        firstScreen.now = now
        let known = firstScreen.facts[key].flatMap { $0.isFresh(at: now) ? $0.condition : nil }
        switch (answer, known) {
        case (.awake, nil), (.awake, .asleep):
            recordWidgetHostPowerState(forHostPublicKeyHex: key, powerState: .awake)
        case let (.awake, .some(condition)):
            recordWidgetHostPowerState(
                forHostPublicKeyHex: key,
                powerState: condition == .locked ? .locked : .awake
            )
        case (.missed(.noNetwork), _), (.missed, .asleep):
            break
        case (.missed, _) where isOld:
            break
        case let (.missed(reason), _):
            if known != nil, reason == .noAnswer {
                recordWidgetHostPowerState(forHostPublicKeyHex: key, powerState: .unknown)
            }
            firstScreen.missedChecks[key] = .next(after: firstScreen.missedChecks[key], reason: reason, at: now)
        }
    }

    func answer(of host: PairedHostRecord) async -> MacProbe {
        guard hasNetwork else { return MacProbe(answer: .missed(.noNetwork)) }
        var best = MacProbe()
        if let nearby = await nearbyResult(of: host) {
            best.record(nearby)
        }
        guard best.answer != .awake else { return best }
        let dials = makeTailnetDials()
        if let engine = try? makeConnectionCheckEngine(dials: dials), let key = try? host.noisePublicKey() {
            for route in host.parsedRoutes.inDialOrder where best.answer != .awake && !Task.isCancelled {
                let result = await engine.diagnoseRoute(route, hostPublicKey: key, timeoutSeconds: 4)
                best.record(result)
            }
        }
        await dials.end()
        return best
    }

    func nearbyResult(of host: PairedHostRecord) async -> RouteDiagnosticResult? {
        guard let nearby = host.discovered(in: discoveredHosts),
              let key = try? host.noisePublicKey(),
              let identity = try? identityStore.loadOrCreateStaticKey()
        else {
            return nil
        }
        let quicProbe: ClientRouteDialer.BonjourRouteProber = { mac, key, seconds throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: identity.key)
            return try await transport.probe(endpoint: mac.endpoint, hostPublicKey: key, timeoutSeconds: seconds)
                .latencyMs
        }
        let probe = bonjourCheckProber ?? quicProbe
        let route = TransportRoute.localNetwork(host: nearby.serviceName, port: nearby.port)
        let status: RouteDiagnosticStatus
        do throws(NetworkAdapterError) {
            status = try await .reachable(latencyMs: probe(nearby, key, 4))
        } catch {
            status = ConnectionCheckEngine.status(of: error.heard(over: route))
        }
        return RouteDiagnosticResult(route: route, status: status)
    }

    private func isTailnetStarting(for host: PairedHostRecord) -> Bool {
        tailnetReach(for: host) == .contactingTailscale
    }

    func noteMac(_ publicKeyHex: String, is powerState: WidgetHostPowerState, at now: Int64) {
        if powerState == .awake || powerState == .locked {
            closeCardOfAMacThatAnswers(publicKeyHex)
        } else {
            firstScreen.routes[publicKeyHex] = nil
        }
        firstScreen.now = now
        firstScreen.missedChecks[publicKeyHex] = nil
        firstScreen.facts[publicKeyHex] = MacCondition(powerState).map { condition in
            MacFact(
                condition: condition,
                atUnixSeconds: now,
                sample: firstScreen.facts[publicKeyHex]?.sample
            )
        }
    }

    func noteMac(withWidgetID hostID: UUID, is powerState: WidgetHostPowerState, at now: Int64) {
        let mac = pairedHosts.first { WidgetHostSnapshot.stableHostID(forPublicKeyHex: $0.publicKeyHex) == hostID }
        if let mac {
            noteMac(mac.publicKeyHex, is: powerState, at: now)
        }
    }

    func noteBattery(_ battery: HostBatteryState?) {
        guard let key = activeConnectedHostPublicKeyHex, let fact = firstScreen.facts[key] else {
            return
        }
        let now = clock()
        firstScreen.now = now
        firstScreen.facts[key] = MacFact(
            condition: fact.condition,
            atUnixSeconds: now,
            sample: battery.map { state in
                BatterySample(
                    battery: MacBattery(percent: Int(state.percent), isCharging: state.isCharging),
                    atUnixSeconds: now
                )
            }
        )
    }

    func noteEndByTheMac(_ ended: EndedSession) {
        noteSessionEnd(ended.end.lastWordOfTheMac)
        if let key = ended.hostPublicKeyHex, ended.end != .macBusy {
            firstScreen.localAnswers[key] = nil
            firstScreen.routes[key] = nil
        }
        noteRefusal(ended)
    }

    func noteRefusal(_ ended: EndedSession) {
        if let key = ended.hostPublicKeyHex, ended.end.refusesThisDevice {
            firstScreen.refusals.insert(key)
        }
    }

    func noteSessionEnd(_ end: MacLastWord) {
        if !connectionState.isConnected, end == .macSleeps, let key = activeConnectedHostPublicKeyHex {
            recordWidgetHostPowerState(forHostPublicKeyHex: key, powerState: .asleep)
        }
        guard connectionState.isConnected,
              firstScreen.endedSessionToken != activeSessionToken,
              let key = activeConnectedHostPublicKeyHex
        else {
            return
        }
        firstScreen.endedSessionToken = activeSessionToken
        firstScreen.sessionEnds[key] = clock()
        firstScreen.checking[key] = nil
        if let route = activeTransportRoute, let host = pairedHosts.first(where: { $0.publicKeyHex == key }) {
            firstScreen.routes[key] = ConfirmedRoute(route: route, at: clock(), host: host)
        } else {
            firstScreen.routes[key] = nil
        }
        if activeTransportRoute?.isLocalNetwork == true {
            firstScreen.localAnswers[key] = clock()
            away.couldOnlyWatch = !connectionState.isHostInputEnabled
            noteLocalSessionEnd()
        }
        firstScreen.chosenMac = pendingConnectAttempt?.hostPublicKeyHex ?? key
        firstScreen.windows[key]?.atUnixSeconds = clock()
        firstScreen.windowsTask?.cancel()
        forgetOldWindowsSoon()
        let isLocked = macUnlockState.hostLockState?.isScreenLocked ?? (firstScreen.facts[key]?.condition == .locked)
        let powerState: WidgetHostPowerState = switch end {
        case .closed: isLocked ? .locked : .awake
        case .macSleeps: .asleep
        case .lost: .unknown
        }
        recordWidgetHostPowerState(forHostPublicKeyHex: key, powerState: powerState)
    }

    func restoreMacFacts() {
        let saved = widgetSnapshotStore.loadRecovering().hosts
        for host in pairedHosts where firstScreen.facts[host.publicKeyHex] == nil {
            let id = WidgetHostSnapshot.stableHostID(forPublicKeyHex: host.publicKeyHex)
            guard let snapshot = saved.first(where: { $0.id == id }),
                  let condition = MacCondition(snapshot.powerState),
                  let savedAt = snapshot.effectivePowerStateUpdatedAtUnixSeconds
            else {
                continue
            }
            firstScreen.facts[host.publicKeyHex] = MacFact(condition: condition, atUnixSeconds: savedAt)
            if condition != .asleep {
                firstScreen.unconfirmed.insert(host.publicKeyHex)
            }
        }
        firstScreen.now = clock()
    }

    func forgetMac(_ publicKeyHex: String) {
        firstScreen.facts[publicKeyHex] = nil
        firstScreen.missedChecks[publicKeyHex] = nil
        firstScreen.sessionEnds[publicKeyHex] = nil
        firstScreen.localAnswers[publicKeyHex] = nil
        firstScreen.routes[publicKeyHex] = nil
        firstScreen.checking[publicKeyHex] = nil
        firstScreen.unconfirmed.remove(publicKeyHex)
        firstScreen.refusals.remove(publicKeyHex)
        firstScreen.windows[publicKeyHex] = nil
        forgetAwayWish(ofMac: publicKeyHex)
        windowIcons.images[publicKeyHex] = nil
        if windowIcons.pending?.host == publicKeyHex { windowIcons.pending = nil }
        firstScreen.macIcons.forget(publicKeyHex)
        firstScreen.icons[publicKeyHex] = nil
        if firstScreen.chosenMac == publicKeyHex {
            firstScreen.chosenMac = nil
        }
    }
}
