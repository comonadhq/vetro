import Foundation
import NetworkAdapters
import TransportCore

extension HostSessionController {
    static let tailnetAdminConsoleURL = URL(string: "https://login.tailscale.com/admin/machines")
    static let remoteSetupPingInterval: Duration = .seconds(30)
    static let tailscaleStartTime: Duration = .seconds(20)

    var tailnetDeviceAdminURL: URL? {
        let nodeName = remoteSetup.nodeState.runningNode?.nodeName
            ?? tailnetSettings.nodeName
            ?? .vetroNode(deviceName: hostDisplayName)
        return Self.tailnetAdminConsoleURL.flatMap { console in
            var components = URLComponents(url: console, resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "q", value: nodeName.rawValue)]
            return components?.url
        }
    }

    var remoteSetupExpiryHint: TailnetExpiryHint? {
        TailnetExpiryHint(
            keyExpiry: remoteSetup.nodeState.runningNode?.keyExpiry,
            now: Date(timeIntervalSince1970: TimeInterval(clock()))
        )
    }

    var tailnetNodeNameForRename: TailnetNodeName? {
        tailnetSettings.nodeName ?? remoteSetup.nodeState.runningNode?.nodeName
    }

    func requestTailnetSignOut() async {
        await readPairedDevices()
        remoteSetup.signOutConfirmation = TailnetSignOutConfirmation(
            pairedPeers: sharing.devices.isReadable ? pairedPeers : nil
        )
        if sharing.devices == .unreadable {
            await reconcileSharing()
        }
    }

    func cancelTailnetSignOut() {
        remoteSetup.signOutConfirmation = nil
    }

    func confirmTailnetSignOut() async {
        remoteSetup.signOutConfirmation = nil
        guard let tailnet = hostTailnet else {
            return
        }
        tailnetSettings.setHasStoredSignIn(false)
        remoteSetup.signOutsInProgress += 1
        defer {
            remoteSetup.signOutsInProgress -= 1
        }
        let relayServer = tailnetRelayServer
        tailnetRelayServer = nil
        remoteSetup.status = nil
        remoteSetup.lastJoin = nil
        do throws(TailnetSignOutError) {
            try await tailnet.signOut(pairings: peerStore)
            remoteSetup.signOutFailure = nil
        } catch {
            remoteSetup.signOutFailure = error
        }
        await relayServer?.stop()
        applyTailnetNodeState(.signedOut(.notSignedIn))
        if let savedPeers = try? await peerStore.loadPeers() {
            pairedPeers = savedPeers
        }
    }

    var isTailnetAvailable: Bool {
        hostTailnet != nil
    }

    var remoteSetupPairedClients: [RemoteSetupPairedClientRow] {
        remoteSetupPairedClientRows(peers: pairedPeers, status: remoteSetup.runningStatus)
    }

    var remoteSetupStep: RemoteSetupStep {
        VetroHost.remoteSetupStep(
            for: remoteSetup.shownState,
            openedSignInURL: remoteSetup.openedSignInURL,
            hasStoredSignIn: tailnetSettings.hasStoredSignIn,
            isHosting: isHosting
        )
    }

    var remoteSetupActions: [RemoteSetupAction] {
        let stepActions = remoteSetupStep.action.map { [$0] } ?? []
        let hasStateToSignOut = tailnetSettings.hasStoredSignIn
            || remoteSetup.signOutFailure != nil
            || remoteSetup.nodeState == .awaitingApproval
        guard hasStateToSignOut, !stepActions.contains(.signOut) else {
            return stepActions
        }
        return stepActions + [.signOut]
    }

    var remoteSetupNodeNameLine: String? {
        remoteSetup.nodeState.runningNode.flatMap { node in
            tailnetNodeNameLine(savedName: tailnetSettings.nodeName, returnedName: node.nodeName)
        }
    }

    func renameTailnetNode(to nodeName: TailnetNodeName) async {
        tailnetSettings.setNodeName(nodeName)
        do throws(TailnetDriverError) {
            try await hostTailnet?.rename(to: nodeName)
        } catch {
            remoteSetup.nodeState = HostTailnet.state(afterFailedStart: error)
        }
    }

    func followTailnetNodeState() {
        guard let tailnet = hostTailnet else {
            return
        }
        Task { [weak self] in
            for await state in await tailnet.stateUpdates() {
                guard let self else {
                    return
                }
                applyTailnetNodeState(state)
            }
        }
    }

    func applyTailnetNodeState(_ state: TailnetNodeState) {
        let wasRunning = remoteSetup.nodeState.runningNode != nil
        remoteSetup.nodeState = state.expiredWhenSignInIsStored(tailnetSettings.hasStoredSignIn)
        openPendingSignInURLIfVisible()
        followTailscaleWait()
        if isHosting {
            applyTailnetAdvert(state.runningNode)
        }
        if state.runningNode != nil, !wasRunning, remoteSetup.signOutsInProgress == 0 {
            remoteSetup.signInPage = .notAsked
            tailnetSettings.setHasStoredSignIn(true)
            Task { await refreshTailscaleRoute() }
        }
        if sharing.setupWork.contains(.remoteAccess) {
            Task { await endRemoteAccessSetupIfDone() }
        }
    }

    func followTailscaleWait() {
        let isOnTheWay = switch remoteSetup.nodeState {
        case .stopped: !remoteSetup.isStoppedByTheOwner
        case .starting: true
        case .signedOut, .awaitingLogin, .awaitingApproval, .running, .failed: false
        }
        guard isHosting, tailnetSettings.hasStoredSignIn, isOnTheWay else {
            endTailscaleWait()
            return
        }
        guard tailscaleWaitTask == nil else {
            return
        }
        tailscaleWaitTask = Task { [weak self, remoteSetupClock] in
            guard await (try? remoteSetupClock.sleep(for: Self.tailscaleStartTime)) != nil else {
                return
            }
            self?.remoteSetup.hasStalled = true
        }
    }

    private func endTailscaleWait() {
        tailscaleWaitTask?.cancel()
        tailscaleWaitTask = nil
        remoteSetup.hasStalled = false
    }

    private func startTailnetAgain() async {
        remoteSetup.isStoppedByTheOwner = false
        endTailscaleWait()
        followTailscaleWait()
        await stopTailnetServing()
        guard !remoteSetup.isStoppedByTheOwner else {
            return
        }
        await signInToTailnet()
    }

    func remoteSetupDidOpen() async {
        remoteSetup.visiblePages += 1
        openPendingSignInURLIfVisible()
        if sharing.isManaged {
            await beginSharingSetupWork(.remoteAccess)
        }
        if let savedPeers = try? await peerStore.loadPeers() {
            pairedPeers = savedPeers
        }
        guard remoteSetup.isPageVisible, remoteSetupWatch == nil, hostTailnet != nil else {
            return
        }
        remoteSetupWatch = Task { await followPairedClientPaths() }
    }

    func followPairedClientPaths() async {
        guard let tailnet = hostTailnet else {
            return
        }
        let statuses = await tailnet.statusUpdates()
        async let followed: Void = followRemoteSetupStatuses(statuses)
        await pingPairedClientsUntilCancelled(through: tailnet)
        await followed
    }

    func remoteSetupDidClose() async {
        remoteSetup.visiblePages = max(0, remoteSetup.visiblePages - 1)
        guard !remoteSetup.isPageVisible else {
            return
        }
        await endRemoteAccessSetupIfDone()
        let watch = remoteSetupWatch
        remoteSetupWatch = nil
        watch?.cancel()
        await watch?.value
    }

    @discardableResult
    func refreshTailnetStatus() async -> TailnetNodeStatus? {
        guard let tailnet = hostTailnet else {
            return nil
        }
        let status = try? await tailnet.status()
        remoteSetup.status = status
        return status
    }

    func performRemoteSetupAction(_ action: RemoteSetupAction) async {
        switch action {
        case .startHosting:
            await turnSharingOn()
        case .signIn, .renew:
            await signInToTailnet()
        case .retry:
            await startTailnetAgain()
        case .signOut:
            await requestTailnetSignOut()
        case .signInAgain:
            await resetTailnetAndSignIn()
        case .cancel:
            remoteSetup.signInPage = .notAsked
            remoteSetup.isStoppedByTheOwner = true
            await stopTailnetServing()
        case .openAdminConsole:
            if let adminConsole = tailnetDeviceAdminURL {
                openURL(adminConsole)
            }
        }
    }

    func keepPairingOfferFresh(preferredMode: PairingChannelMode? = nil) async throws {
        while !Task.isCancelled, canShowPairingCode {
            let mode = preferredMode ?? activePairingOffer?.mode ?? .qrCode
            let current = try activePairingOffer.flatMap { offer in
                try offer.mode == mode && isPairingOfferCurrent(offer) ? offer : nil
            }
            let next: ActivePairingOffer? = if let current {
                current
            } else {
                try await beginNextPairing(mode: mode)
            }
            guard let shown = next else {
                return
            }
            do {
                repeat {
                    try await Task.sleep(for: waits.pairingCodeLook)
                } while canShowPairingCode && shown.ticket.secondsLeft(nowUnixSeconds: clock()) > 0
            } catch {
                return
            }
        }
    }

    private var canShowPairingCode: Bool {
        isHosting && !hasPairedNewDevice && activeSessionID == nil
    }

    private func beginNextPairing(mode: PairingChannelMode) async throws -> ActivePairingOffer? {
        do {
            return try await beginPairing(mode: mode)
        } catch {
            guard hasPairedNewDevice || activeSessionID != nil else {
                throw error
            }
            return nil
        }
    }

    private func isPairingOfferCurrent(_ offer: ActivePairingOffer) throws -> Bool {
        guard offer.manualCodeCheck != .denied else {
            return false
        }
        guard !offer.isUsed else {
            return true
        }
        guard offer.ticket.secondsLeft(nowUnixSeconds: clock()) > 0 else {
            return false
        }
        switch offer.mode {
        case .qrCode:
            guard offer.tailnetAdvert == tailnetAdvert, let port = listeningPort else {
                return false
            }
            return try offer.advertisedRoutes == buildPairingRoutes(advertisedHost: nil, port: port)
        case .manualDetails:
            return true
        }
    }

    func renewStaleQRCodeOffer() async {
        guard let offer = activePairingOffer,
              offer.mode == .qrCode,
              (try? isPairingOfferCurrent(offer)) == false
        else {
            return
        }
        _ = try? await beginPairing(mode: .qrCode)
    }

    func noteTailnetJoin(of peer: PairedPeer) async {
        guard let nodeID = peer.tailnetNodeID,
              let joinedPeer = await refreshTailnetStatus()?.peers.first(where: { $0.stableNodeID == nodeID })
        else {
            return
        }
        remoteSetup.lastJoin = TailnetJoin(deviceName: peer.name, nodeName: tailnetPeerNodeName(joinedPeer))
    }

    func startTailnetServing(expectedEpoch epoch: UInt64) async {
        guard let tailnet = hostTailnet, let arbiter = sessionArbiter, tailnetRelayServer == nil else {
            return
        }
        remoteSetup.isStoppedByTheOwner = false
        let relayServer = HostQuicServer(arbiter: arbiter, tailnetRelay: tailnet)
        tailnetRelayServer = relayServer
        let relayPort: UInt16
        do {
            relayPort = try await relayServer.listen()
        } catch {
            await discardTailnetRelay(relayServer)
            lastError = HostErrorNotice(
                area: .tailnet,
                message: "Tailscale couldn’t start on this Mac. Quit Vetro, then open it again."
            )
            return
        }
        guard isHosting, hostingEpoch == epoch, tailnetRelayServer === relayServer else {
            await discardTailnetRelay(relayServer)
            return
        }
        do throws(TailnetDriverError) {
            try await tailnet.serve(quicLoopbackPort: relayPort, arbiter: arbiter)
        } catch {
            let isCurrent = tailnetRelayServer === relayServer
            await discardTailnetRelay(relayServer)
            if isCurrent {
                remoteSetup.nodeState = HostTailnet.state(afterFailedStart: error)
            }
        }
    }

    func stopTailnetServing() async {
        let relayServer = tailnetRelayServer
        tailnetRelayServer = nil
        remoteSetup.status = nil
        remoteSetup.lastJoin = nil
        await hostTailnet?.stopServing()
        await relayServer?.stop()
    }

    private func signInToTailnet() async {
        guard let tailnet = hostTailnet else {
            return
        }
        remoteSetup.signInPage = .asked
        remoteSetup.signOutFailure = nil
        openPendingSignInURLIfVisible()
        if !isHosting {
            do {
                try await startHostingForRemoteSignIn()
            } catch {
                return
            }
        }
        await startTailnetServing(expectedEpoch: hostingEpoch)
        guard tailnetRelayServer != nil,
              let status = try? await tailnet.status(),
              status.backendState == .needsLogin,
              status.signInURL == nil
        else {
            return
        }
        do throws(TailnetDriverError) {
            try await tailnet.signIn()
        } catch {
            remoteSetup.nodeState = HostTailnet.state(afterFailedStart: error)
        }
    }

    private func resetTailnetAndSignIn() async {
        guard let tailnet = hostTailnet else {
            return
        }
        tailnetSettings.setHasStoredSignIn(false)
        await stopTailnetServing()
        do throws(TailnetDriverError) {
            try await tailnet.resetState()
        } catch {
            remoteSetup.nodeState = HostTailnet.state(afterFailedStart: error)
            return
        }
        await signInToTailnet()
    }

    private func openPendingSignInURLIfVisible() {
        guard remoteSetup.isPageVisible,
              case let .awaitingLogin(signInURL, reason) = remoteSetup.nodeState,
              remoteSetup.signInPage.opensByItself(signInURL, reason: reason),
              case let .success(approved) = checkSignInApprovalURL(signInURL.absoluteString)
        else {
            return
        }
        remoteSetup.signInPage = .opened(approved.url)
        openURL(approved.url)
    }

    private func followRemoteSetupStatuses(_ statuses: AsyncStream<TailnetNodeStatus>) async {
        for await status in statuses {
            remoteSetup.status = status
        }
    }

    private func pingPairedClientsUntilCancelled(through tailnet: HostTailnet) async {
        while !Task.isCancelled {
            await ping(Set(pairedPeers.compactMap(\.tailnetNodeID)), through: tailnet)
            do {
                try await remoteSetupClock.sleep(for: Self.remoteSetupPingInterval)
            } catch {
                return
            }
        }
    }

    private func discardTailnetRelay(_ relayServer: HostQuicServer) async {
        if tailnetRelayServer === relayServer {
            tailnetRelayServer = nil
        }
        await relayServer.stop()
    }
}

private func ping(_ nodeIDs: Set<TailnetStableNodeID>, through tailnet: HostTailnet) async {
    await withTaskGroup(of: Void.self) { group in
        for nodeID in nodeIDs {
            group.addTask {
                _ = try? await tailnet.ping(nodeID)
            }
        }
    }
}
