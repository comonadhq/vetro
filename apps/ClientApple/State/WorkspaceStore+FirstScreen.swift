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

enum MacLastWord: Equatable {
    case closed
    case macSleeps
    case lost
}

struct FirstScreenRuntime {
    var facts: [String: MacFact] = [:]
    var missedChecks: [String: MissedMacChecks] = [:]
    var sessionEnds: [String: Int64] = [:]
    var endedSessionToken: UUID?
    var windows: [String: RecentWindows] = [:]
    var wanted: WantedPlace?
    var arrived: VetroFunction?
    var isCameraQuestionDue: @MainActor () -> Bool = {
        AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined
    }

    var windowsPause = Duration.seconds(1)
    var windowsLife = Duration.seconds(RecentWindows.freshSeconds)
    var windowsTask: Task<Void, Never>?
    var now: Int64 = 0
}

extension WorkspaceStore {
    func macState(of host: PairedHostRecord) -> MacState {
        guard hasNetwork else {
            return .missed(.noNetwork)
        }
        return MacState.of(
            fact: firstScreen.facts[host.publicKeyHex],
            missed: firstScreen.missedChecks[host.publicKeyHex],
            isRouteStarting: isTailnetStarting(for: host),
            now: firstScreen.now
        )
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
            firstScreen.missedChecks = [:]
        }
        while !Task.isCancelled, isSceneActive {
            await checkMacs()
            try? await Task.sleep(for: .seconds(30))
        }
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
            for host in pairedHosts where quickSleepHolds[host.publicKeyHex] == nil && (each || needsCheck(host)) {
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

    private func check(_ host: PairedHostRecord) async {
        let key = host.publicKeyHex
        let before = firstScreen.facts[key]?.atUnixSeconds
        let answer = await answer(of: host)
        guard !Task.isCancelled, pairedHosts.contains(where: { $0.publicKeyHex == host.publicKeyHex }) else {
            return
        }
        noteAnswer(answer, of: key, isOld: firstScreen.facts[key]?.atUnixSeconds != before)
    }

    func noteAnswer(_ answer: MacAnswer, of key: String, isOld: Bool) {
        let now = clock()
        firstScreen.now = now
        let known = firstScreen.facts[key].flatMap { $0.isFresh(at: now) ? $0.condition : nil }
        switch (answer, known) {
        case (.awake, nil), (.awake, .asleep):
            recordWidgetHostPowerState(forHostPublicKeyHex: key, powerState: .awake)
        case (.awake, _):
            closeCardOfAMacThatAnswers(key)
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

    private func answer(of host: PairedHostRecord) async -> MacAnswer {
        guard hasNetwork else {
            return .missed(.noNetwork)
        }
        let nearby = await nearbyAnswer(of: host)
        guard nearby != .awake else {
            return .awake
        }
        let dials = makeTailnetDials()
        var best = nearby
        if let engine = try? makeConnectionCheckEngine(dials: dials), let key = try? host.noisePublicKey() {
            for route in host.parsedRoutes where best != .awake && !Task.isCancelled {
                let result = await engine.diagnoseRoute(route, hostPublicKey: key, timeoutSeconds: 4)
                best = .best(best, MacAnswer(result.status))
            }
        }
        await dials.end()
        return best
    }

    private func nearbyAnswer(of host: PairedHostRecord) async -> MacAnswer {
        let fingerprint = String(host.publicKeyHex.prefix(16))
        guard let nearby = discoveredHosts.first(where: { $0.hostPublicKeyFingerprint == fingerprint }),
              let key = try? host.noisePublicKey(),
              let identity = try? identityStore.loadOrCreateStaticKey()
        else {
            return .missed(.noAnswer)
        }
        let quicProbe: ClientRouteDialer.BonjourRouteProber = { mac, key, seconds throws(NetworkAdapterError) in
            let transport = ClientQuicTransport(clientStaticKey: identity.key)
            return try await transport.probe(endpoint: mac.endpoint, hostPublicKey: key, timeoutSeconds: seconds)
                .latencyMs
        }
        let probe = bonjourCheckProber ?? quicProbe
        do throws(NetworkAdapterError) {
            _ = try await probe(nearby, key, 4)
            return .awake
        } catch {
            let route = TransportRoute.localNetwork(host: nearby.serviceName, port: nearby.port)
            return MacAnswer(ConnectionCheckEngine.status(of: error.heard(over: route)))
        }
    }

    private func isTailnetStarting(for host: PairedHostRecord) -> Bool {
        tailnetReach(for: host) == .contactingTailscale
    }

    func noteMac(_ publicKeyHex: String, is powerState: WidgetHostPowerState, at now: Int64) {
        if powerState == .awake || powerState == .locked {
            closeCardOfAMacThatAnswers(publicKeyHex)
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

    func noteSessionEnd(_ end: MacLastWord) {
        dropWantedPlace(of: activeSessionToken)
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
        }
        firstScreen.now = clock()
    }

    func forgetMac(_ publicKeyHex: String) {
        firstScreen.facts[publicKeyHex] = nil
        firstScreen.missedChecks[publicKeyHex] = nil
        firstScreen.sessionEnds[publicKeyHex] = nil
        firstScreen.windows[publicKeyHex] = nil
    }
}
