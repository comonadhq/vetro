import Foundation
import NetworkAdapters
import TransportCore

extension HostSessionController {
    static let tailnetAdminConsoleURL = URL(string: "https://login.tailscale.com/admin/machines")

    var isTailnetAvailable: Bool {
        hostTailnet != nil
    }

    var hasSavedRemoteRoute: Bool {
        guard let store = cloudflareConfigStore,
              let hostname = try? store.loadConfig()?.hostname,
              (try? store.loadTunnelToken()) != nil
        else {
            return false
        }
        return !hostname.isEmpty
    }

    var remoteSetupPairedClients: [RemoteSetupPairedClientRow] {
        remoteSetupPairedClientRows(peers: pairedPeers, status: remoteSetup.status)
    }

    var remoteSetupStep: RemoteSetupStep {
        VetroHost.remoteSetupStep(
            for: remoteSetup.nodeState,
            openedSignInURL: remoteSetup.openedSignInURL,
            hasStoredSignIn: tailnetSettings.hasStoredSignIn,
            isHosting: isHosting
        )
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
        if isHosting {
            applyTailnetAdvert(state.runningNode)
        }
        if state.runningNode != nil, !wasRunning {
            tailnetSettings.setHasStoredSignIn(true)
            Task { await refreshTailscaleRoute() }
        }
    }

    func remoteSetupDidOpen() async {
        remoteSetup.isWindowVisible = true
        openPendingSignInURLIfVisible()
        if let savedPeers = try? await peerStore.loadPeers() {
            pairedPeers = savedPeers
        }
        guard let tailnet = hostTailnet else {
            return
        }
        var pingedNodes: Set<TailnetStableNodeID> = []
        await withTaskGroup(of: Void.self) { group in
            for nodeID in pairedPeers.compactMap(\.tailnetNodeID) where pingedNodes.insert(nodeID).inserted {
                group.addTask {
                    _ = try? await tailnet.ping(nodeID)
                }
            }
        }
        await refreshTailnetStatus()
    }

    func remoteSetupDidClose() {
        remoteSetup.isWindowVisible = false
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
            try? await startHosting()
        case .signIn, .retry:
            await signInToTailnet()
        case .signInAgain:
            await resetTailnetAndSignIn()
        case .cancel:
            await stopTailnetServing()
        case .openAdminConsole:
            if let adminConsole = Self.tailnetAdminConsoleURL {
                openURL(adminConsole)
            }
        }
    }

    func keepRemoteSetupOfferFresh() async {
        while !Task.isCancelled, isHosting, remoteSetup.nodeState.runningNode != nil {
            if activePairingOffer?.mode == .manualDetails {
                return
            }
            let current = activePairingOffer.flatMap { offer in
                offer.ticket.expiresAtUnixSeconds > clock() && offer.tailnetAdvert == tailnetAdvert ? offer : nil
            }
            let shown: ActivePairingOffer
            if let current {
                shown = current
            } else if let fresh = try? await beginPairing(mode: .qrCode) {
                shown = fresh
            } else {
                return
            }
            let secondsLeft = max(1, shown.ticket.expiresAtUnixSeconds - clock())
            do {
                try await Task.sleep(for: .seconds(secondsLeft))
            } catch {
                return
            }
        }
    }

    func renewStaleQRCodeOffer() async {
        guard let offer = activePairingOffer, offer.mode == .qrCode, offer.tailnetAdvert != tailnetAdvert else {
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
        let relayServer = HostQuicServer(arbiter: arbiter, tailnetRelay: tailnet)
        tailnetRelayServer = relayServer
        let relayPort: UInt16
        do {
            relayPort = try await relayServer.listen()
        } catch {
            await discardTailnetRelay(relayServer)
            lastErrorMessage = "Vetro could not open its local tailnet relay port."
            return
        }
        guard isHosting, hostingEpoch == epoch, tailnetRelayServer === relayServer else {
            await discardTailnetRelay(relayServer)
            return
        }
        do throws(TailnetDriverError) {
            try await tailnet.serve(quicLoopbackPort: relayPort, arbiter: arbiter)
        } catch {
            await discardTailnetRelay(relayServer)
            remoteSetup.nodeState = HostTailnet.state(afterFailedStart: error)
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
        remoteSetup.openedSignInURL = nil
        if !isHosting {
            do {
                try await startHosting()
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
        guard remoteSetup.isWindowVisible,
              case let .awaitingLogin(signInURL, _) = remoteSetup.nodeState,
              signInURL != remoteSetup.openedSignInURL
        else {
            return
        }
        remoteSetup.openedSignInURL = signInURL
        openURL(signInURL)
    }

    private func discardTailnetRelay(_ relayServer: HostQuicServer) async {
        if tailnetRelayServer === relayServer {
            tailnetRelayServer = nil
        }
        await relayServer.stop()
    }
}
