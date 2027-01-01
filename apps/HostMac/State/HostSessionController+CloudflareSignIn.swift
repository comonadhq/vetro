import Foundation
import NetworkAdapters
import TransportCore
import VirtualDisplayRuntime

extension HostSessionController {
    var isCloudflareSignInAvailable: Bool {
        cloudflaredSignInProvisioner != nil
    }

    var hasSavedLocalCloudflareTunnel: Bool {
        cloudflareState.savedLocalTunnelSummary != nil
    }

    var cloudflareSetupStep: CloudflareSetupStep {
        TransportCore.cloudflareSetupStep(for: cloudflareState.signInState)
    }

    var preferredCloudflareSubdomain: CloudflareTunnelName {
        CloudflareTunnelName.vetroTunnel(deviceName: hostDisplayName)
    }

    func signInToCloudflare(
        loopbackPort: UInt16 = HostDualWebSocketServer.defaultLoopbackPort
    ) async {
        clearError(in: .tunnel)
        cloudflareState.signOutConfirmation = nil
        sharing.settings.setIsTunnelOff(false)
        do {
            _ = try optionalDraftAccessSnapshot()
        } catch {
            cloudflareState.signInState = .failed(.tunnelStartFailed)
            return
        }
        guard let provisioner = cloudflaredSignInProvisioner else {
            cloudflareState.signInState = .failed(.cloudflaredUnavailable)
            lastError = HostErrorNotice(area: .tunnel, message: cloudflareSetupStep.line)
            return
        }
        let lastTask = cloudflareSignInTask
        lastTask?.cancel()
        let attemptID = UUID()
        cloudflareSignInAttemptID = attemptID
        let subdomain = preferredCloudflareSubdomain
        let task = Task { @MainActor [weak self, limit = waits.teardown] in
            if let lastTask {
                _ = await TeardownDeadline.wait(for: lastTask, until: .now + limit)
            }
            guard let self, isSignInAttemptCurrent(attemptID) else {
                return
            }
            await runCloudflareSignInFlow(
                attemptID: attemptID,
                provisioner: provisioner,
                preferredSubdomain: subdomain,
                loopbackPort: loopbackPort
            )
        }
        cloudflareSignInTask = task
        await task.value
        if cloudflareSignInTask == task {
            cloudflareSignInTask = nil
        }
        if cloudflareSignInAttemptID == attemptID {
            cloudflareSignInAttemptID = nil
        }
        await endRemoteAccessSetupIfDone()
    }

    func cancelCloudflareSignIn() {
        cloudflareSignInAttemptID = nil
        cloudflareSignInTask?.cancel()
        let shouldTearDownOwnedStartup = cloudflareSignInOwnedStartEpoch.map { $0 == cloudflareEpoch } ?? false
        cloudflareSignInOwnedStartEpoch = nil
        clearError(in: .tunnel)
        switch cloudflareState.signInState {
        case .awaitingBrowserSignIn, .provisioningTunnel, .failed:
            cloudflareState.signInState = .signedOut
        case .signedOut, .running:
            break
        }
        if shouldTearDownOwnedStartup {
            cloudflareEpoch &+= 1
            let cancelEpoch = cloudflareEpoch
            Task { @MainActor [weak self] in
                await self?.tearDownCloudflareTunnel(forEpoch: cancelEpoch)
            }
        }
    }

    func openCloudflareSignInURL() {
        guard case let .awaitingBrowserSignIn(signInURL?) = cloudflareState.signInState else {
            return
        }
        openURL(signInURL)
    }

    func requestCloudflareSignOut() async {
        if let savedPeers = try? await peerStore.loadPeers() {
            pairedPeers = savedPeers
        }
        let host = cloudflareState.namedHostname.isEmpty
            ? (cloudflareState.savedLocalTunnelSummary?.hostname ?? "Cloudflare Tunnel")
            : cloudflareState.namedHostname
        cloudflareState.signOutConfirmation = CloudflareSignOutConfirmation(
            hostname: host,
            pairedCount: pairedPeers.count
        )
    }

    func cancelCloudflareSignOut() {
        cloudflareState.signOutConfirmation = nil
    }

    func confirmCloudflareSignOut() async {
        cloudflareState.signOutConfirmation = nil
        let expectedSignOutEpoch = cloudflareEpoch &+ 1
        await stopCloudflareTunnel()
        guard cloudflareEpoch == expectedSignOutEpoch, cloudflareSignInAttemptID == nil else { return }
        do {
            try cloudflareConfigStore?.clear()
        } catch {
            lastError = HostErrorNotice(area: .tunnel, message: HostKeychainProblem.signInLeft.message)
            loadSavedCloudflareDraft()
            return
        }
        cloudflareState.ownsNamedTunnel = false
        cloudflareState.namedHostname = ""
        cloudflareState.tunnelTokenDraft = ""
        cloudflareState.accessTeamDomain = ""
        cloudflareState.accessAudience = ""
        cloudflareState.accessAllowedEmails = ""
        cloudflareState.savedLocalTunnelSummary = nil
        cloudflareState.signInState = .signedOut
        clearError(in: .tunnel)
        if let savedPeers = try? await peerStore.loadPeers() {
            pairedPeers = savedPeers
        }
        await renewStaleQRCodeOffer()
    }

    private struct LocalTunnelStartRequest {
        let summary: CloudflareManagedTunnelSummary
        let hostname: CloudflareHostname
        let credentials: CloudflareTunnelCredentials
        let loopbackPort: UInt16
        let accessSnapshot: ValidatedCloudflareAccessSnapshot?
        let signInAttemptID: UUID?
    }

    func startSavedCloudflareTunnel(loopbackPort: UInt16? = nil) async {
        clearError(in: .tunnel)
        cloudflareState.signOutConfirmation = nil
        sharing.settings.setIsTunnelOff(false)
        if !isHosting {
            let expectedHostingEpoch = hostingEpoch &+ 1
            let beforeCloudflareEpoch = cloudflareEpoch
            do {
                try await startHostingForRemoteSignIn()
            } catch {
                if hostingEpoch == expectedHostingEpoch,
                   cloudflareEpoch == beforeCloudflareEpoch,
                   cloudflareSignInAttemptID == nil,
                   cloudflareState.activeRoute == nil {
                    cloudflareState.signInState = .failed(.tunnelStartFailed)
                }
                return
            }
            guard isHosting, hostingEpoch == expectedHostingEpoch else {
                return
            }
            if case .running = cloudflareState.signInState {
                return
            }
        }
        await launchSavedLocalCloudflareTunnel(expectedEpoch: hostingEpoch, loopbackPortOverride: loopbackPort)
    }

    func restoreSavedCloudflareTunnelIfConfigured(expectedEpoch epoch: UInt64) async {
        guard isHosting,
              hostingEpoch == epoch,
              cloudflareState.activeRoute == nil,
              !sharing.settings.isTunnelOff,
              cloudflaredSupervisor != nil
        else {
            return
        }
        await launchSavedLocalCloudflareTunnel(expectedEpoch: epoch, loopbackPortOverride: nil)
    }

    private func launchSavedLocalCloudflareTunnel(
        expectedEpoch epoch: UInt64,
        loopbackPortOverride: UInt16?
    ) async {
        guard isHosting,
              hostingEpoch == epoch,
              let store = cloudflareConfigStore,
              let config = try? store.loadConfig(),
              config.authKind == .localCredentials,
              let summary = config.managedTunnelSummary,
              let credentials = try? store.loadLocalCredentials(),
              let validatedHost = CloudflareHostname(validating: config.hostname)
        else {
            return
        }
        let persistedAccess = ValidatedCloudflareAccessSnapshot(config: config)
        let request = LocalTunnelStartRequest(
            summary: summary,
            hostname: validatedHost,
            credentials: credentials,
            loopbackPort: loopbackPortOverride ?? config.loopbackPort,
            accessSnapshot: persistedAccess,
            signInAttemptID: nil
        )
        try? await startLocallyManagedCloudflareTunnel(
            request,
            persistToKeychain: false,
            syncAccessDrafts: true
        )
    }

    private func isSignInAttemptCurrent(_ attemptID: UUID) -> Bool {
        cloudflareSignInAttemptID == attemptID && !Task.isCancelled
    }

    private func runCloudflareSignInFlow(
        attemptID: UUID,
        provisioner: any CloudflaredSignInProvisioning,
        preferredSubdomain: CloudflareTunnelName,
        loopbackPort: UInt16
    ) async {
        if !isHosting {
            do {
                try await startHostingForRemoteSignIn()
            } catch {
                if isSignInAttemptCurrent(attemptID) {
                    cloudflareState.signInState = .failed(.cloudflaredUnavailable)
                }
                return
            }
        }
        guard isSignInAttemptCurrent(attemptID) else {
            return
        }
        cloudflareState.signInState = .awaitingBrowserSignIn(signInURL: nil)
        let provisioned: CloudflareProvisionedTunnel
        do throws(CloudflareSignInFailure) {
            provisioned = try await provisioner.signInAndProvision(
                preferredSubdomain: preferredSubdomain,
                onSignInURL: { [weak self] url in
                    await MainActor.run {
                        guard let self, self.isSignInAttemptCurrent(attemptID) else { return }
                        self.cloudflareState.signInState = .awaitingBrowserSignIn(signInURL: url)
                    }
                },
                onPhaseChange: { [weak self] phase in
                    await MainActor.run {
                        guard let self, self.isSignInAttemptCurrent(attemptID) else { return }
                        self.cloudflareState.signInState = phase
                    }
                }
            )
        } catch .signInCancelled {
            if cloudflareSignInAttemptID == attemptID {
                cloudflareState.signInState = .signedOut
            }
            return
        } catch {
            if isSignInAttemptCurrent(attemptID) {
                cloudflareState.signInState = .failed(error)
                lastError = HostErrorNotice(area: .tunnel, message: cloudflareSetupStep.line)
            }
            return
        }
        guard isSignInAttemptCurrent(attemptID) else {
            return
        }
        await finishProvisionedTunnel(provisioned, attemptID: attemptID, loopbackPort: loopbackPort)
    }

    private func finishProvisionedTunnel(
        _ provisioned: CloudflareProvisionedTunnel,
        attemptID: UUID,
        loopbackPort: UInt16
    ) async {
        guard isSignInAttemptCurrent(attemptID) else {
            return
        }
        guard let validatedHost = CloudflareHostname(validating: provisioned.hostname) else {
            cloudflareState.signInState = .failed(.zoneResolutionFailed)
            lastError = HostErrorNotice(area: .tunnel, message: cloudflareSetupStep.line)
            return
        }
        let accessSnapshot: ValidatedCloudflareAccessSnapshot?
        do {
            accessSnapshot = try optionalDraftAccessSnapshot()
        } catch {
            if isSignInAttemptCurrent(attemptID) {
                cloudflareState.signInState = .failed(.tunnelStartFailed)
            }
            return
        }
        let summary = CloudflareManagedTunnelSummary(
            tunnelID: provisioned.tunnelID,
            tunnelName: provisioned.tunnelName,
            hostname: validatedHost.rawValue,
            zoneName: provisioned.zoneName,
            accessConfigured: accessSnapshot != nil,
            accessCapability: provisioned.accessCapability
        )
        let request = LocalTunnelStartRequest(
            summary: summary,
            hostname: validatedHost,
            credentials: provisioned.credentials,
            loopbackPort: loopbackPort,
            accessSnapshot: accessSnapshot,
            signInAttemptID: attemptID
        )
        do {
            try await startLocallyManagedCloudflareTunnel(
                request,
                persistToKeychain: true,
                syncAccessDrafts: false
            )
        } catch {
            clearSupersededSignInProgress(for: attemptID)
        }
    }

    private func clearSupersededSignInProgress(for attemptID: UUID) {
        guard isSignInAttemptCurrent(attemptID) else { return }
        switch cloudflareState.signInState {
        case .awaitingBrowserSignIn, .provisioningTunnel:
            cloudflareState.signInState = .signedOut
        case .signedOut, .running, .failed:
            break
        }
    }

    private func startLocallyManagedCloudflareTunnel(
        _ request: LocalTunnelStartRequest,
        persistToKeychain: Bool,
        syncAccessDrafts: Bool
    ) async throws(NetworkAdapterError) {
        guard isHosting, let arbiter = sessionArbiter else {
            throw .connectionClosed
        }
        if let attemptID = request.signInAttemptID, !isSignInAttemptCurrent(attemptID) {
            throw .connectionClosed
        }
        let validator = try buildLocalTunnelValidator(for: request.accessSnapshot)
        let (startEpoch, startHostingEpoch) = try await beginCloudflareTransition()
        if let attemptID = request.signInAttemptID {
            guard isSignInAttemptCurrent(attemptID) else {
                throw .connectionClosed
            }
            cloudflareSignInOwnedStartEpoch = startEpoch
        }
        defer {
            if cloudflareSignInOwnedStartEpoch == startEpoch {
                cloudflareSignInOwnedStartEpoch = nil
            }
        }
        let wsServer = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .namedTunnel(accessValidator: validator),
            clock: clock
        )
        dualWebSocketServer = wsServer
        let boundPort: UInt16
        let route: TransportRoute
        do throws(NetworkAdapterError) {
            boundPort = try await wsServer.listen(port: request.loopbackPort)
            try ensureLocalStartCurrent(
                startEpoch: startEpoch,
                startHostingEpoch: startHostingEpoch,
                attemptID: request.signInAttemptID
            )
            route = try await launchLocalTunnelRoute(request, boundPort: boundPort, startEpoch: startEpoch)
            try ensureLocalStartCurrent(
                startEpoch: startEpoch,
                startHostingEpoch: startHostingEpoch,
                attemptID: request.signInAttemptID
            )
            if persistToKeychain {
                try persistLocalTunnelConfig(request)
            }
        } catch {
            await cleanupFailedLocalTunnelStart(
                wsServer: wsServer,
                startEpoch: startEpoch,
                startHostingEpoch: startHostingEpoch,
                attemptID: request.signInAttemptID,
                error: error
            )
            throw error
        }

        publishStartedLocalTunnel(
            request,
            route: route,
            boundPort: boundPort,
            syncAccessDrafts: syncAccessDrafts
        )
        await renewStaleQRCodeOffer()
    }

    private func launchLocalTunnelRoute(
        _ request: LocalTunnelStartRequest,
        boundPort: UInt16,
        startEpoch: UInt64
    ) async throws(NetworkAdapterError) -> TransportRoute {
        guard let supervisor = cloudflaredSupervisor else {
            return request.hostname.transportRoute
        }
        await configureCloudflaredSupervisorCallbacks(on: supervisor)
        return try await supervisor.startLocallyManagedNamedTunnel(
            hostname: request.hostname,
            credentials: request.credentials,
            loopbackPort: boundPort,
            startEpoch: startEpoch
        )
    }

    private func persistLocalTunnelConfig(_ request: LocalTunnelStartRequest) throws(NetworkAdapterError) {
        guard let store = cloudflareConfigStore else {
            return
        }
        let config = HostCloudflareNamedConfig(
            hostname: request.hostname.rawValue,
            loopbackPort: request.loopbackPort,
            accessTeamDomain: request.accessSnapshot?.teamDomain ?? "",
            accessAudience: request.accessSnapshot?.audience ?? "",
            accessAllowedEmails: request.accessSnapshot?.allowedEmails ?? [],
            tunnelID: request.summary.tunnelID,
            tunnelName: request.summary.tunnelName,
            zoneName: request.summary.zoneName,
            authKind: .localCredentials
        )
        try store.save(config: config, localCredentials: request.credentials)
    }

    private func publishStartedLocalTunnel(
        _ request: LocalTunnelStartRequest,
        route: TransportRoute,
        boundPort: UInt16,
        syncAccessDrafts: Bool
    ) {
        cloudflareState.ownsNamedTunnel = true
        cloudflareState.namedHostname = request.hostname.rawValue
        cloudflareState.tunnelTokenDraft = ""
        (cloudflareState.activeRoute, cloudflareState.isAccessApplied) = (route, request.accessSnapshot != nil)
        cloudflareState.loopbackPort = boundPort
        cloudflareState.isQuickTunnelEnabled = false
        cloudflareState.quickTunnelExpiresAtUnixSeconds = nil
        cloudflareState.statusSummary = "Named: \(request.hostname.rawValue)"
        cloudflareState.savedLocalTunnelSummary = request.summary
        cloudflareState.signInState = .running(request.summary)
        if syncAccessDrafts {
            syncAccessDraftFields(from: request.accessSnapshot)
        }
    }

    private func ensureLocalStartCurrent(
        startEpoch: UInt64,
        startHostingEpoch: UInt64,
        attemptID: UUID?
    ) throws(NetworkAdapterError) {
        try ensureCloudflareStartCurrent(startEpoch: startEpoch, startHostingEpoch: startHostingEpoch)
        if let attemptID, !isSignInAttemptCurrent(attemptID) {
            throw .connectionClosed
        }
    }

    private func cleanupFailedLocalTunnelStart(
        wsServer: HostDualWebSocketServer,
        startEpoch: UInt64,
        startHostingEpoch: UInt64,
        attemptID: UUID?,
        error: NetworkAdapterError
    ) async {
        await cloudflaredSupervisor?.stop(minimumEpoch: startEpoch)
        if dualWebSocketServer === wsServer {
            dualWebSocketServer = nil
        }
        await wsServer.stop()
        let isAttemptStillCurrent = if let attemptID {
            isSignInAttemptCurrent(attemptID)
        } else {
            cloudflareSignInAttemptID == nil
        }
        guard isAttemptStillCurrent, isHosting, hostingEpoch == startHostingEpoch, cloudflareEpoch == startEpoch else {
            return
        }
        lastError = .cloudflareStartFailure(error)
        cloudflareState.signInState = .failed(.tunnelStartFailed)
    }
}
