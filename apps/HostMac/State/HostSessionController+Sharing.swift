import Foundation
import NetworkAdapters
import TransportCore

extension HostSessionController {
    static let preferredLANPort = TailnetRoute.vetroPort

    var currentSharingGoal: SharingGoal {
        sharingGoal(for: SharingGoalInput(
            wish: sharing.wish,
            devices: sharing.devices,
            setupWork: sharing.setupWork,
            hasSession: activeSessionID != nil
        ))
    }

    func startManagingSharing(networkPaths: any NetworkPathMonitoring = SystemNetworkPathMonitor()) async {
        guard !sharing.isManaged else {
            return
        }
        sharing.isManaged = true
        followNetwork(networkPaths)
        if sharing.wish == .off {
            _ = remoteUpdate.relaunchResumeStore.consumeValid(nowUnixSeconds: clock())
        } else if await resumeHostingAfterUpdateRelaunchIfNeeded(), sharing.wish == .notSet {
            sharing.setupWork.insert(.updateResume)
        }
        await reconcileSharing()
    }

    func stopManagingSharing() {
        sharing.isManaged = false
        sharingRetryTask?.cancel()
        sharingNetworkTask?.cancel()
    }

    func turnSharingOn() async {
        setSharingWish(.on)
        await reconcileSharing()
    }

    func turnSharingOff() async {
        setSharingWish(.off)
        sharing.setupWork = []
        sharingRetryTask?.cancel()
        await stopHosting()
    }

    func beginSharingSetupWork(_ work: SharingSetupWork) async {
        sharing.setupWork.insert(work)
        await reconcileSharing()
    }

    func endSharingSetupWork(_ work: SharingSetupWork) async {
        guard sharing.setupWork.remove(work) != nil else {
            return
        }
        await reconcileSharing()
    }

    func startHostingForRemoteSignIn() async throws {
        guard sharing.isManaged else {
            try await startHosting()
            return
        }
        guard sharing.wish == .on else {
            throw NetworkAdapterError.connectionFailed("Sharing is off")
        }
        await beginSharingSetupWork(.remoteSignIn)
        guard isHosting else {
            throw NetworkAdapterError.connectionFailed("Sharing did not start")
        }
    }

    func reconcileSharing() async {
        guard sharing.isManaged else {
            return
        }
        if let runningPass = sharingPassTask {
            needsAnotherSharingPass = true
            await runningPass.value
            return
        }
        let pass = Task { @MainActor in
            repeat {
                needsAnotherSharingPass = false
                await runSharingPass()
            } while needsAnotherSharingPass && sharing.isManaged
            sharingPassTask = nil
        }
        sharingPassTask = pass
        await pass.value
    }

    private func setSharingWish(_ wish: SharingWish) {
        sharing.settings.setWish(wish)
        sharing.wish = wish
    }

    private func runSharingPass() async {
        guard !remoteUpdate.isRelaunchCommitted else {
            return
        }
        sharingRetryTask?.cancel()
        await readPairedDevices()
        switch currentSharingGoal {
        case .listen:
            guard !isHosting else {
                return
            }
            await startListening()
            if !isHosting, currentSharingGoal == .listen {
                scheduleSharingRetry()
            }
        case .keep:
            scheduleSharingRetry()
        case .stop:
            if isHosting {
                await stopHosting()
            }
        }
    }

    private func readPairedDevices() async {
        do {
            let peers = try await peerStore.loadPeers()
            pairedPeers = peers
            sharing.devices = .loaded(count: peers.count)
        } catch {
            sharing.devices = .unreadable
        }
    }

    private func startListening() async {
        sharing.isStarting = true
        defer { sharing.isStarting = false }
        for port in [Self.preferredLANPort, 0] where currentSharingGoal == .listen && sharing.isManaged {
            do {
                try await startHosting(port: port)
                return
            } catch {
                continue
            }
        }
    }

    private func scheduleSharingRetry() {
        sharingRetryTask?.cancel()
        sharingRetryTask = Task { [weak self, sharingRetryDelay] in
            try? await Task.sleep(for: sharingRetryDelay)
            guard !Task.isCancelled else {
                return
            }
            await self?.reconcileSharing()
        }
    }

    private func followNetwork(_ monitor: any NetworkPathMonitoring) {
        let paths = monitor.updates()
        sharingNetworkTask = Task { [weak self] in
            for await path in paths {
                await self?.networkChanged(isUp: path.isSatisfied)
            }
        }
    }

    private func networkChanged(isUp: Bool) async {
        let didReturn = isUp && !sharing.hasNetwork
        if sharing.hasNetwork != isUp {
            sharing.hasNetwork = isUp
        }
        guard didReturn else {
            return
        }
        await reconcileSharing()
        if isHosting, cloudflareState.activeRoute == nil {
            await restoreSavedCloudflareTunnelIfConfigured(expectedEpoch: hostingEpoch)
        }
    }
}
