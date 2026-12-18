import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

struct PendingTailnetPairing: Equatable, Sendable {
    let uri: String
    let hostPublicKeyHex: String
    let hostName: String
    let route: TailnetRoute
    let signerLoginName: String?
    let expiresAtUnixSeconds: Int64
    let deniedNodeLoginName: String?
}

enum TailnetSignInPhase: Equatable, Sendable {
    case idle
    case starting
    case waiting
    case interrupted
}

enum TailnetSignInSheet: Equatable, Sendable {
    case signIn
    case renew
}

enum PendingTailnetPairingStep: Equatable, Sendable {
    case waitForReach(TailnetReach)
    case pair
    case rescan

    static func next(reach: TailnetReach, nowUnixSeconds: Int64, expiresAtUnixSeconds: Int64) -> Self {
        guard reach == .ready else {
            return .waitForReach(reach)
        }
        return nowUnixSeconds < expiresAtUnixSeconds ? .pair : .rescan
    }
}

extension TransportRoute {
    var tailnetRoute: TailnetRoute? {
        guard case let .tailnet(route) = self else {
            return nil
        }
        return route
    }
}

extension PairedHostRecord {
    var tailnetRoute: TailnetRoute? {
        tailscaleRoute?.tailnetRoute
    }
}

extension WorkspaceStore {
    static let tailnetStatusFreshnessSeconds: TimeInterval = 10

    nonisolated static func tailnetPacketPathDialer(
        node: ClientTailnet?,
        hostStore: PairedHostStore
    ) -> TailnetDialEndpointResolver {
        { route in
            guard let node else {
                return nil
            }
            let savedNodeID = await (try? hostStore.loadHosts())?
                .first { $0.tailnetRoute == route }?
                .stableNodeID
                .flatMap { try? TailnetStableNodeID(validating: $0) }
            return await node.dialEndpoint(for: route, stableNodeID: savedNodeID)
        }
    }

    func makeTailnetDials() -> TailnetDialScope {
        let node = clientTailnet
        return TailnetDialScope(resolve: tailnetDialEndpoint) { endpoint in
            await node?.closeDialEndpoint(endpoint)
        }
    }

    var reachNodeState: TailnetNodeState {
        guard tailnetCommand == .run, tailnetNodeState == .stopped, tailnetSettings.hasStoredSignIn else {
            return tailnetNodeState
        }
        return .starting
    }

    var signInSheetNodeState: TailnetNodeState {
        guard tailnetSignInPhase == .starting, tailnetNodeState == .stopped else {
            return tailnetNodeState
        }
        return .starting
    }

    func tailnetPageStatus(isStalled: Bool = false) -> TailnetPageStatus {
        TailnetPageStatus(
            isRemoteAccessOn: isRemoteAccessOn,
            node: reachNodeState,
            isStalled: isStalled,
            onlyReachableMacName: pairedHosts.count > 1 ? freeIncludedHostName() : nil
        )
    }

    var tailnetPageHosts: [TailnetPageHostRow] {
        tailnetStatus.map { tailnetPageHostRows(hosts: pairedHosts, status: $0) } ?? []
    }

    func tailnetPageDidOpen() async {
        guard let clientTailnet else {
            return
        }
        let nodeIDs = Set(
            pairedHosts
                .filter { host in host.tailscaleRoute.map { access(to: host, over: $0) == .allowed } ?? false }
                .compactMap { $0.stableNodeID.flatMap { try? TailnetStableNodeID(validating: $0) } }
        )
        await withTaskGroup(of: Void.self) { group in
            for nodeID in nodeIDs {
                group.addTask {
                    _ = try? await clientTailnet.ping(nodeID)
                }
            }
        }
        if let snapshot = try? await clientTailnet.statusSnapshot() {
            tailnetStatus = snapshot
        }
    }

    func tailnetReach(for host: PairedHostRecord, now: Date = Date()) -> TailnetReach {
        let route = host.tailnetRoute
        return reachHost(
            TailnetReachInput(
                allowance: hostAllowance(forHostPublicKeyHex: host.publicKeyHex),
                isRemoteAccessOn: isRemoteAccessOn,
                node: reachNodeState,
                hostSignerLoginName: host.signerLoginName,
                hostRoute: route,
                session: tailnetSessionRoute(for: host),
                hostPeer: route.flatMap { route in
                    tailnetPeerReport(
                        stableNodeID: host.stableNodeID,
                        route: route,
                        routeTest: tailnetRouteTests[host.publicKeyHex] ?? .untested,
                        now: now
                    )
                }
            )
        )
    }

    func pendingTailnetPairingStep(now: Date = Date()) -> PendingTailnetPairingStep? {
        pendingTailnetPairing.map { pendingTailnetPairingStep(for: $0, now: now) }
    }

    func pendingTailnetPairing(
        after error: ClientPairingError,
        uri: String,
        payload: PairingPayload
    ) -> PendingTailnetPairing? {
        let deniedNodeLoginName: String?
        if case .tailnetPeerDenied = error, case let .running(node) = tailnetNodeState {
            deniedNodeLoginName = node.account.loginName
        } else if case .transportFailed = error {
            deniedNodeLoginName = nil
        } else {
            return nil
        }
        let routes = payload.endpoints.compactMap { try? QRScannerAdapter.parseTransportRoute($0) }
        let hostPublicKeyHex = payload.hostPublicKey.hexString
        guard let route = routes.lazy.compactMap(\.tailnetRoute).first,
              access(toHostPublicKeyHex: hostPublicKeyHex, over: .tailnet(route)) == .allowed
        else {
            return nil
        }
        let pending = PendingTailnetPairing(
            uri: uri,
            hostPublicKeyHex: hostPublicKeyHex,
            hostName: payload.hostName,
            route: route,
            signerLoginName: payload.signerLoginName,
            expiresAtUnixSeconds: payload.expiresAtUnixSeconds,
            deniedNodeLoginName: deniedNodeLoginName
        )
        guard case .waitForReach = pendingTailnetPairingStep(for: pending, now: Date()) else {
            return nil
        }
        return pending
    }

    private func pendingTailnetPairingStep(for pending: PendingTailnetPairing, now: Date) -> PendingTailnetPairingStep {
        let reach = reachHost(
            TailnetReachInput(
                allowance: hostAllowance(forHostPublicKeyHex: pending.hostPublicKeyHex),
                isRemoteAccessOn: isRemoteAccessOn,
                node: reachNodeState,
                hostSignerLoginName: pending.signerLoginName,
                hostRoute: pending.route,
                session: .none,
                hostPeer: tailnetPeerReport(
                    stableNodeID: nil,
                    route: pending.route,
                    routeTest: pendingRouteTest(of: pending),
                    now: now
                )
            )
        )
        return .next(reach: reach, nowUnixSeconds: clock(), expiresAtUnixSeconds: pending.expiresAtUnixSeconds)
    }

    private func pendingRouteTest(of pending: PendingTailnetPairing) -> TailnetRouteTest {
        guard case let .running(node) = tailnetNodeState, node.account.loginName == pending.deniedNodeLoginName else {
            return .passed
        }
        return .deniedByHost(
            reason: String(localized: "\(pending.hostName) does not allow this device on its tailnet.")
        )
    }

    @discardableResult
    func enqueueTailnetPolicy(presence: TailnetAppPresence? = nil) -> Task<Void, Never> {
        if let presence {
            tailnetPresence = presence
        }
        return enqueueTailnetStep { await $0.applyTailnetPolicy() }
    }

    func enqueueTailnetStep<Value: Sendable>(
        _ step: @escaping @MainActor (WorkspaceStore) async -> Value
    ) -> Task<Value, Never> {
        let previous = tailnetPolicyTail
        let next = Task { @MainActor in
            await previous?.value
            return await step(self)
        }
        tailnetPolicyTail = Task { _ = await next.value }
        return next
    }

    func setRemoteAccessOn(_ isOn: Bool) async {
        isRemoteAccessOn = isOn
        tailnetSettings.setRemoteAccessOn(isOn)
        await enqueueTailnetPolicy().value
    }

    func signInToTailnet(deviceName: String) async {
        guard let clientTailnet else {
            lastErrorMessage = "Remote access is not available on this device."
            return
        }
        await enqueueTailnetStep { store in
            store.setClientDeviceName(deviceName)
            await store.runTailnetSignIn(clientTailnet)
        }.value
    }

    func endTailnetSignIn() {
        tailnetSignInPhase = .idle
    }

    func resetTailnetState() async -> Bool {
        guard let clientTailnet else {
            return false
        }
        return await enqueueTailnetStep { await $0.runTailnetReset(clientTailnet) }.value
    }

    func useAnotherTailnetAccount() async {
        guard let clientTailnet else {
            return
        }
        await enqueueTailnetStep { store in
            store.tailnetSettings.setHasStoredSignIn(false)
            await store.runTailnetCommand { () throws(TailnetDriverError) in
                try await clientTailnet.useAnotherAccount()
            }
        }.value
    }

    func retryTailnetReach(for host: PairedHostRecord?) async {
        if case .running = tailnetNodeState, let host {
            tailnetRouteTests[host.publicKeyHex] = nil
            await testTailnetRoute(of: host)
            return
        }
        guard let clientTailnet else {
            return
        }
        await enqueueTailnetStep { store in
            await store.runTailnetCommand { () throws(TailnetDriverError) in
                try await clientTailnet.restart()
            }
        }.value
    }

    func receiveTailnetState(_ state: TailnetNodeState) async {
        setTailnetNodeStateIfChanged(state.expiredWhenSignInIsStored(tailnetSettings.hasStoredSignIn))
        if state == .awaitingApproval, !tailnetSettings.isApprovalPending {
            tailnetSettings.setApprovalPending(true)
        }
        if state.endsTailnetSessions {
            await failOverFromTailnetNodeLoss()
        }
        guard case .running = state, let clientTailnet else {
            forgetTailnetStatus()
            return
        }
        if !tailnetSettings.hasStoredSignIn {
            tailnetSettings.setHasStoredSignIn(true)
        }
        if tailnetSettings.isApprovalPending {
            tailnetSettings.setApprovalPending(false)
        }
        guard let snapshot = try? await clientTailnet.statusSnapshot() else {
            return
        }
        tailnetStatus = snapshot
        testUntestedTailnetRoutes(now: snapshot.readAt)
    }

    private func setTailnetNodeStateIfChanged(_ next: TailnetNodeState) {
        if tailnetNodeState != next {
            tailnetNodeState = next
        }
    }

    private func applyTailnetPolicy() async {
        guard let clientTailnet else {
            return
        }
        await followTailnetIfNeeded(clientTailnet)
        let effectivePresence: TailnetAppPresence =
            (tailnetPresence == .background && tailnetBackgroundLeaseCount > 0)
            ? .foreground
            : tailnetPresence
        let remoteAccessOn = isRemoteAccessOn
        let hasStoredSignIn = tailnetSettings.hasStoredSignIn
        let nextCommand = clientNodeCommand(
            TailnetClientContext(presence: effectivePresence, isRemoteAccessOn: remoteAccessOn)
        )
        if tailnetCommand != nextCommand {
            tailnetCommand = nextCommand
        }
        if tailnetCommand == .stop {
            forgetTailnetStatus()
            if tailnetSignInPhase != .idle {
                tailnetSignInPhase = .interrupted
            }
        }
        await runTailnetCommand { () throws(TailnetDriverError) in
            try await clientTailnet.apply(
                presence: effectivePresence,
                remoteAccessOn: remoteAccessOn,
                hasStoredSignIn: hasStoredSignIn
            )
        }
        if tailnetCommand == .run, tailnetSignInPhase == .interrupted {
            await runTailnetSignIn(clientTailnet)
        }
    }

    func beginBackgroundTailnetPowerLease() async -> Bool {
        guard clientTailnet != nil, isRemoteAccessOn, tailnetSettings.hasStoredSignIn else {
            return false
        }
        tailnetBackgroundLeaseCount += 1
        await enqueueTailnetPolicy().value
        return true
    }

    func endBackgroundTailnetPowerLease() async {
        guard tailnetBackgroundLeaseCount > 0 else {
            return
        }
        tailnetBackgroundLeaseCount -= 1
        await enqueueTailnetPolicy().value
    }

    func waitForTailnetRunningForPowerIntent(timeoutSeconds: TimeInterval = 3.0) async -> Bool {
        guard let clientTailnet else {
            return false
        }
        let deadline = ContinuousClock.now + .seconds(max(0.05, timeoutSeconds))
        while ContinuousClock.now < deadline, !Task.isCancelled {
            if case .running = tailnetNodeState {
                return true
            }
            if (try? await clientTailnet.statusSnapshot()) != nil {
                return true
            }
            switch tailnetNodeState {
            case .failed, .signedOut, .awaitingLogin, .awaitingApproval:
                return false
            case .stopped, .starting:
                try? await Task.sleep(for: .milliseconds(25))
            case .running:
                return true
            }
        }
        if case .running = tailnetNodeState {
            return true
        }
        return (try? await clientTailnet.statusSnapshot()) != nil
    }

    func runTailnetSignIn(_ clientTailnet: ClientTailnet) async {
        let nodeName = TailnetNodeName.vetroNode(deviceName: clientDeviceName)
        tailnetSettings.setNodeName(nodeName)
        tailnetSignOutFailure = nil
        tailnetSignInPhase = .starting
        await runTailnetCommand { () throws(TailnetDriverError) in
            try await clientTailnet.signIn(nodeName: nodeName)
        }
        if tailnetSignInPhase == .starting {
            tailnetSignInPhase = .waiting
        }
    }

    private func runTailnetReset(_ clientTailnet: ClientTailnet) async -> Bool {
        tailnetSettings.setHasStoredSignIn(false)
        forgetTailnetStatus()
        do throws(TailnetDriverError) {
            try await clientTailnet.resetState()
        } catch {
            setTailnetNodeStateIfChanged(ClientTailnet.state(afterFailedStart: error))
            return false
        }
        return true
    }

    func runTailnetCommand(_ command: () async throws(TailnetDriverError) -> Void) async {
        do throws(TailnetDriverError) {
            try await command()
        } catch {
            setTailnetNodeStateIfChanged(ClientTailnet.state(afterFailedStart: error))
        }
    }

    func followTailnetIfNeeded(_ clientTailnet: ClientTailnet) async {
        guard tailnetFollowTask == nil else {
            return
        }
        let updates = await clientTailnet.stateUpdates()
        guard tailnetFollowTask == nil else {
            return
        }
        tailnetFollowTask = Task { @MainActor [weak self] in
            for await state in updates {
                await self?.receiveTailnetState(state)
            }
        }
    }

    private func forgetTailnetStatus() {
        if tailnetStatus != nil {
            tailnetStatus = nil
        }
        if !tailnetRouteTests.isEmpty {
            tailnetRouteTests = [:]
        }
    }

    private func tailnetSessionRoute(for host: PairedHostRecord) -> TailnetSessionRoute {
        guard connectionState.isConnected,
              activeConnectedHostPublicKeyHex == host.publicKeyHex,
              let route = activeTransportRoute
        else {
            return .none
        }
        guard case .tailnet = route else {
            return .otherRoute
        }
        return .tailnet
    }

    private func tailnetPeerReport(
        stableNodeID: String?,
        route: TailnetRoute,
        routeTest: TailnetRouteTest,
        now: Date
    ) -> TailnetHostPeerReport? {
        guard let status = tailnetStatus, let peer = status.peer(stableNodeID: stableNodeID, route: route) else {
            return nil
        }
        return TailnetHostPeerReport(
            isOnline: peer.path != .offline,
            isFresh: now.timeIntervalSince(status.readAt) <= Self.tailnetStatusFreshnessSeconds,
            routeTest: routeTest
        )
    }

    private func testUntestedTailnetRoutes(now: Date) {
        for host in pairedHosts where tailnetRouteTests[host.publicKeyHex] == nil {
            guard !tailnetRouteTestsInFlight.contains(host.publicKeyHex),
                  tailnetReach(for: host, now: now) == .findingRoute,
                  let route = host.tailnetRoute,
                  tailnetPeerReport(stableNodeID: host.stableNodeID, route: route, routeTest: .untested, now: now)?
                      .isOnline == true
            else {
                continue
            }
            Task { @MainActor [weak self] in
                await self?.testTailnetRoute(of: host)
            }
        }
    }

    private func testTailnetRoute(of host: PairedHostRecord) async {
        guard let route = host.tailnetRoute,
              tailnetRouteTestsInFlight.insert(host.publicKeyHex).inserted
        else {
            return
        }
        defer { tailnetRouteTestsInFlight.remove(host.publicKeyHex) }
        let result: RouteDiagnosticResult
        let dials = makeTailnetDials()
        do {
            let engine = try makeConnectionCheckEngine(dials: dials)
            result = try await engine.diagnoseRoute(
                .tailnet(route),
                hostPublicKey: host.noisePublicKey(),
                hostAllowance: liveHostAllowance(forHostPublicKeyHex: host.publicKeyHex)
            )
            await dials.end()
        } catch {
            tailnetRouteTests[host.publicKeyHex] = .failed(
                reason: String(localized: "The saved pairing of \(host.hostName) does not open.")
            )
            return
        }
        guard tailnetStatus != nil else {
            return
        }
        tailnetRouteTests[host.publicKeyHex] = Self.routeTest(from: result.status)
    }

    private static func routeTest(from status: RouteDiagnosticStatus) -> TailnetRouteTest {
        switch status {
        case .reachable:
            .passed
        case .peerDeniedByHost:
            .deniedByHost(reason: String(localized: status.localizedDetail ?? "Tailscale access denied."))
        case .tierRestricted, .authFailed, .unreachable:
            .failed(reason: String(localized: status.localizedDetail ?? "Route check failed."))
        }
    }
}
