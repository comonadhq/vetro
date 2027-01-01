import CoreProtocol
import Foundation
import NetworkAdapters
import TransportCore

extension HostSessionController {
    static let preferredLANPort = TailnetRoute.vetroPort

    var currentSharingGoal: SharingGoal {
        sharingGoal(for: SharingGoalInput(
            wish: sharing.wish,
            devices: keyProblem == .keyIsMissing ? .keyMissing : sharing.devices,
            setupWork: sharing.setupWork,
            hasSession: activeSessionID != nil,
            hasTemporaryTunnel: cloudflareState.hasTemporaryTunnel
        ))
    }

    func startManagingSharing(networkPaths: any NetworkPathMonitoring = SystemNetworkPathMonitor()) async {
        guard !sharing.isManaged else {
            return
        }
        sharing.isManaged = true
        followPowerSource()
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
        stopFollowingPowerSource()
    }

    var canSetUpRemoteAccess: Bool {
        !sharing.isManaged || sharing.wish == .on
    }

    var remoteSetupNextStep: String? {
        guard canSetUpRemoteAccess else {
            return "Start sharing first."
        }
        guard isTailnetAvailable else {
            return hasUnusableKey ? emptyDevicesLine : "Quit Vetro, then open it again."
        }
        return VetroHost.remoteSetupNextStep(
            for: remoteSetup.shownState,
            hasStoredSignIn: tailnetSettings.hasStoredSignIn,
            isHosting: isHosting
        )
    }

    func shutdownForTermination() async {
        stopAgentHook()
        stopManagingSharing()
        ask.isOn = false
        ask.services.closeDesktop()
        let assistant = Task { await ask.services.assistant.shutdown() }
        let speech = Task { await ask.services.preferences.speech.shutdown() }
        let deadline = ContinuousClock.now + waits.teardown
        let reason = quitReason
        let stopped = markHostingStopped()
        await endConnection(ofSession: stopped.sessionID, reason: reason, until: subDeadline(within: deadline))
        let signInTask = cloudflareSignInTask
        let tunnelStopTask = Task { await stopCloudflareTunnel() }
        await stopHosting(teardownDeadline: deadline, stopped: stopped)
        await awaitPriorHostingStop(tunnelStopTask, deadline: deadline)
        await awaitPriorHostingStop(signInTask, deadline: deadline)
        await assistant.value
        await speech.value
    }

    private var quitReason: RevokeSessionReason {
        guard activeSessionWelcomeSent else {
            return .hostStopped
        }
        return remoteUpdate.driver.isRelaunchingForUpdate ? .hostUpdating : .hostQuit
    }

    func turnSharingOn() async {
        saveSharingOn()
        await reconcileSharing()
    }

    func saveSharingOn() {
        setSharingWish(.on)
        sharing.setupWork.remove(.updateResume)
    }

    func turnSharingOff() async {
        setSharingWish(.off)
        sharing.setupWork.remove(.updateResume)
        sharingRetryTask?.cancel()
        await stopHosting()
    }

    func turnTunnelOff() async {
        sharing.settings.setIsTunnelOff(true)
        await stopCloudflareTunnel()
        await reconcileSharing()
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

    func noteScreenRecordingRequest() {
        noteScreen(.asked)
        sharing.settings.setHasAskedForScreen(true)
        guard !sharing.setup.isOpen else {
            sharing.settings.setIsScreenCheckDue(true)
            return
        }
        let isPairing = sharing.setupWork.contains(.pairing) && !hasPairedNewDevice
        sharing.settings.setReturnPlace(isPairing ? .pairDevice : .permissions)
    }

    func pairDeviceDidClose() async {
        dismissPairingOffer()
        if !pairedPeers.isEmpty {
            endReturnToPairDevice()
        }
        await endSharingSetupWork(.pairing)
    }

    func endReturnToPairDevice() {
        if sharing.settings.returnPlace == .pairDevice {
            sharing.settings.setReturnPlace(nil)
        }
    }

    func startHostingForRemoteSignIn() async throws {
        guard sharing.isManaged else {
            try await startHosting()
            return
        }
        guard sharing.wish == .on else {
            throw NetworkAdapterError.connectionFailed("Sharing is off")
        }
        await beginSharingSetupWork(.remoteAccess)
        guard isHosting else {
            throw NetworkAdapterError.connectionFailed("Sharing didn’t start")
        }
    }

    func endRemoteAccessSetupIfDone() async {
        guard !remoteSetup.isPageVisible, !isRemoteSignInInProgress else {
            return
        }
        await endSharingSetupWork(.remoteAccess)
    }

    var isRemoteSignInInProgress: Bool {
        guard cloudflareSignInAttemptID == nil else {
            return true
        }
        return switch remoteSetup.nodeState {
        case let .awaitingLogin(signInURL, _): signInURL == remoteSetup.openedSignInURL
        case .starting: !tailnetSettings.hasStoredSignIn
        case .stopped, .signedOut, .awaitingApproval, .running, .failed: false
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
        updateAwakeHold()
    }

    private func runSharingPass() async {
        guard !remoteUpdate.isRelaunchCommitted else {
            return
        }
        sharingRetryTask?.cancel()
        lookAgainForTheMissingKey()
        await readPairedDevices()
        switch currentSharingGoal {
        case .listen:
            if !isHosting {
                await startListening()
            }
            let needsRetry = isHosting ? sharing.devices == .unreadable : currentSharingGoal == .listen
            if needsRetry {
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

    private func lookAgainForTheMissingKey() {
        guard keyProblem == .keyIsMissing, sharing.wish == .on else {
            return
        }
        let earlierError = lastError
        let isBack = (try? ensureServerReady()) != nil
        lastError = isBack && earlierError == .keyIsMissing ? nil : earlierError
    }

    func readPairedDevices() async {
        defer { updateAwakeHold() }
        do {
            let peers = try await peerStore.loadPeers()
            pairedPeers = peers
            sharing.devices = .loaded(count: peers.count)
        } catch SystemKeychainRecordBackend.savedByANewerVersion {
            sharing.devices = .savedByANewerVersion
            lastError = .savedByANewerVersion
        } catch {
            sharing.devices = .unreadable
        }
    }

    var shownDevices: PairedDeviceList {
        if keyProblem == .keyIsMissing {
            return .keyMissing
        }
        return [lastError, keyProblem].contains(.savedByANewerVersion) ? .savedByANewerVersion : sharing.devices
    }

    var shownPairingOffer: ActivePairingOffer? {
        isHosting && shownDevices.isReadable ? activePairingOffer : nil
    }

    var hasUnusableKey: Bool {
        [.savedByANewerVersion, .keyMissing].contains(shownDevices)
    }

    func startAgainWithANewKey() async {
        guard shownDevices == .keyMissing, let identityStore else {
            return
        }
        let hasEarlierKey = identityStore.hasKey()
        identityStore.forgetMissingKey()
        guard (try? ensureServerReady()) != nil else {
            return
        }
        if !hasEarlierKey {
            await removeDevicesOfTheEarlierKey()
        }
        lastError = nil
        await reconcileSharing()
    }

    private func removeDevicesOfTheEarlierKey() async {
        for device in await (try? peerStore.loadPeers()) ?? [] {
            guard let publicKey = try? device.noisePublicKey() else { continue }
            try? await peerStore.revokePeer(publicKey: publicKey)
        }
    }

    var emptyDevicesLine: String {
        switch shownDevices {
        case .unreadable: HostKeychainProblem.devices.message
        case .savedByANewerVersion: HostErrorNotice.savedByANewerVersion.message
        case .keyMissing: HostErrorNotice.keyIsMissing.message
        case .unread: "Vetro reads its devices. Wait a moment."
        case .loaded: "No paired devices yet."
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
        if case .failed(.tunnelStartFailed) = cloudflareState.signInState {
            await restoreSavedCloudflareTunnelIfConfigured(expectedEpoch: hostingEpoch)
        }
    }
}
