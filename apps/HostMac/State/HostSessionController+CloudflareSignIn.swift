import Foundation
import NetworkAdapters
import TransportCore

extension HostSessionController {
    static let cloudflareAccessDashboardURL = URL(string: "https://one.dash.cloudflare.com/")

    var isCloudflareSignInAvailable: Bool {
        cloudflaredSignInProvisioner != nil
    }

    var cloudflareSetupStep: CloudflareSetupStep {
        TransportCore.cloudflareSetupStep(for: cloudflareState.signInState)
    }

    var preferredCloudflareSubdomain: CloudflareTunnelName {
        let draft = cloudflareState.subdomainDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !draft.isEmpty, let validated = CloudflareTunnelName(validating: draft) {
            return validated
        }
        return CloudflareTunnelName.vetroTunnel(deviceName: hostDisplayName)
    }

    func signInToCloudflare(
        loopbackPort: UInt16 = HostDualWebSocketServer.defaultLoopbackPort
    ) async {
        clearError(in: .tunnel)
        cloudflareState.signOutConfirmation = nil
        guard let provisioner = cloudflaredSignInProvisioner else {
            cloudflareState.signInState = .failed(.cloudflaredUnavailable)
            lastError = HostErrorNotice(area: .tunnel, message: cloudflareSetupStep.line)
            return
        }
        cloudflareSignInTask?.cancel()
        let attemptID = UUID()
        cloudflareSignInAttemptID = attemptID
        let subdomain = preferredCloudflareSubdomain
        let task = Task { @MainActor [weak self] in
            guard let self else {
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
    }

    func cancelCloudflareSignIn() {
        cloudflareSignInAttemptID = nil
        cloudflareSignInTask?.cancel()
        cloudflareSignInTask = nil
        cloudflareEpoch &+= 1
        let cancelEpoch = cloudflareEpoch
        clearError(in: .tunnel)
        switch cloudflareState.signInState {
        case .awaitingBrowserSignIn, .provisioningTunnel, .failed:
            cloudflareState.signInState = .signedOut
        case .signedOut, .running:
            break
        }
        Task { @MainActor [weak self] in
            await self?.tearDownCloudflareTunnel(forEpoch: cancelEpoch)
        }
    }

    func openCloudflareSignInURL() {
        guard case let .awaitingBrowserSignIn(signInURL?) = cloudflareState.signInState else {
            return
        }
        openURL(signInURL)
    }

    func openCloudflareAccessDashboard() {
        guard let url = Self.cloudflareAccessDashboardURL else {
            return
        }
        openURL(url)
    }

    private struct ValidatedAccessSnapshot {
        let teamDomain: String
        let audience: String
        let allowedEmails: [String]
        let policy: CloudflareAccessPolicy

        init?(config: HostCloudflareNamedConfig) {
            guard let policy = config.accessPolicy else {
                return nil
            }
            teamDomain = config.accessTeamDomain.trimmingCharacters(in: .whitespacesAndNewlines)
            audience = config.accessAudience.trimmingCharacters(in: .whitespacesAndNewlines)
            allowedEmails = Array(Set(
                config.accessAllowedEmails
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            )).sorted()
            self.policy = policy
        }

        init(teamDomain: String, audience: String, allowedEmails: [String], policy: CloudflareAccessPolicy) {
            self.teamDomain = teamDomain
            self.audience = audience
            self.allowedEmails = allowedEmails
            self.policy = policy
        }
    }

    func applyCloudflareAccessPolicy() async throws(NetworkAdapterError) {
        clearError(in: .tunnel)
        guard case .cloudflareNamedTunnel = cloudflareState.activeRoute,
              !cloudflareState.isQuickTunnelEnabled,
              let wsServer = dualWebSocketServer
        else {
            let message = "Start a Cloudflare Named Tunnel before applying an Access policy."
            lastError = HostErrorNotice(area: .tunnel, message: message)
            throw .connectionFailed(message)
        }
        let snapshot = try requiredDraftAccessSnapshot()
        let validator = try makeNamedTunnelValidator(accessPolicy: snapshot.policy)
        await wsServer.setRouteMode(.namedTunnel(accessValidator: validator))
        if activeTransportKind == .cloudflareNamedTunnel, let sessionID = activeSessionID {
            stopTunnelCongestionSampler()
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
        }
        persistUpdatedCloudflareAccessPolicy(snapshot)
        if case let .running(summary) = cloudflareState.signInState {
            let updated = CloudflareManagedTunnelSummary(
                tunnelID: summary.tunnelID,
                tunnelName: summary.tunnelName,
                hostname: summary.hostname,
                zoneName: summary.zoneName,
                accessConfigured: true,
                accessCapability: summary.accessCapability
            )
            cloudflareState.signInState = .running(updated)
            cloudflareState.savedLocalTunnelSummary = updated
        }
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
        await stopCloudflareTunnel()
        try? cloudflareConfigStore?.clear()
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
        let accessSnapshot: ValidatedAccessSnapshot?
        let signInAttemptID: UUID?
    }

    func restoreSavedCloudflareTunnelIfConfigured(expectedEpoch epoch: UInt64) async {
        guard isHosting,
              hostingEpoch == epoch,
              cloudflareState.activeRoute == nil,
              cloudflaredSupervisor != nil,
              let store = cloudflareConfigStore,
              let config = try? store.loadConfig(),
              config.authKind == .localCredentials,
              let summary = config.managedTunnelSummary,
              let credentials = try? store.loadLocalCredentials(),
              let validatedHost = CloudflareHostname(validating: config.hostname)
        else {
            return
        }
        let persistedAccess = ValidatedAccessSnapshot(config: config)
        let request = LocalTunnelStartRequest(
            summary: summary,
            hostname: validatedHost,
            credentials: credentials,
            loopbackPort: config.loopbackPort,
            accessSnapshot: persistedAccess,
            signInAttemptID: nil
        )
        do {
            try await startLocallyManagedCloudflareTunnel(request, persistToKeychain: false)
            syncAccessDraftFields(from: persistedAccess)
        } catch {
            if hostingEpoch == epoch {
                cloudflareState.signInState = .failed(.tunnelStartFailed)
            }
        }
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
                try await startHosting()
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
        let accessSnapshot = optionalDraftAccessSnapshot()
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
            try await startLocallyManagedCloudflareTunnel(request, persistToKeychain: true)
        } catch {
            if isSignInAttemptCurrent(attemptID) {
                cloudflareState.signInState = .failed(.tunnelStartFailed)
            }
        }
    }

    private func startLocallyManagedCloudflareTunnel(
        _ request: LocalTunnelStartRequest,
        persistToKeychain: Bool
    ) async throws(NetworkAdapterError) {
        guard isHosting, let arbiter = sessionArbiter else {
            throw .connectionClosed
        }
        if let attemptID = request.signInAttemptID, !isSignInAttemptCurrent(attemptID) {
            throw .connectionClosed
        }
        let validator: CloudflareAccessJWKSValidator? = if let accessSnapshot = request.accessSnapshot {
            try makeNamedTunnelValidator(accessPolicy: accessSnapshot.policy)
        } else {
            nil
        }
        let (startEpoch, startHostingEpoch) = try await beginCloudflareTransition()
        if let attemptID = request.signInAttemptID, !isSignInAttemptCurrent(attemptID) {
            throw .connectionClosed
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
            if let supervisor = cloudflaredSupervisor {
                await configureCloudflaredSupervisorCallbacks(on: supervisor)
                route = try await supervisor.startLocallyManagedNamedTunnel(
                    hostname: request.hostname,
                    credentials: request.credentials,
                    loopbackPort: boundPort,
                    startEpoch: startEpoch
                )
            } else {
                route = request.hostname.transportRoute
            }
            try ensureLocalStartCurrent(
                startEpoch: startEpoch,
                startHostingEpoch: startHostingEpoch,
                attemptID: request.signInAttemptID
            )
        } catch {
            await cleanupFailedLocalTunnelStart(
                wsServer: wsServer,
                startEpoch: startEpoch,
                attemptID: request.signInAttemptID,
                error: error
            )
            throw error
        }

        publishStartedLocalTunnel(request, route: route, boundPort: boundPort, persistToKeychain: persistToKeychain)
        await renewStaleQRCodeOffer()
    }

    private func publishStartedLocalTunnel(
        _ request: LocalTunnelStartRequest,
        route: TransportRoute,
        boundPort: UInt16,
        persistToKeychain: Bool
    ) {
        cloudflareState.namedHostname = request.hostname.rawValue
        cloudflareState.tunnelTokenDraft = ""
        cloudflareState.activeRoute = route
        cloudflareState.loopbackPort = boundPort
        cloudflareState.isQuickTunnelEnabled = false
        cloudflareState.quickTunnelExpiresAtUnixSeconds = nil
        cloudflareState.statusSummary = "Named: \(request.hostname.rawValue)"
        cloudflareState.savedLocalTunnelSummary = request.summary
        cloudflareState.signInState = .running(request.summary)

        if persistToKeychain, let store = cloudflareConfigStore {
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
            try? store.save(config: config, localCredentials: request.credentials)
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
        attemptID: UUID?,
        error: NetworkAdapterError
    ) async {
        await cloudflaredSupervisor?.stop(minimumEpoch: startEpoch)
        if let attemptID, !isSignInAttemptCurrent(attemptID) {
            if dualWebSocketServer === wsServer {
                dualWebSocketServer = nil
            }
            await wsServer.stop()
            return
        }
        await cleanupFailedCloudflareStart(wsServer: wsServer, startEpoch: startEpoch, error: error)
    }

    private func optionalDraftAccessSnapshot() -> ValidatedAccessSnapshot? {
        let domain = cloudflareState.accessTeamDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        let audience = cloudflareState.accessAudience.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !domain.isEmpty, !audience.isEmpty else {
            return nil
        }
        let emails = Array(Self.parseTailscalePolicyFilterEntries(cloudflareState.accessAllowedEmails)).sorted()
        let policy = CloudflareAccessPolicy(
            teamDomain: domain,
            requiredAudience: audience,
            allowedEmails: emails.isEmpty ? nil : Set(emails)
        )
        return ValidatedAccessSnapshot(
            teamDomain: domain,
            audience: audience,
            allowedEmails: emails,
            policy: policy
        )
    }

    private func requiredDraftAccessSnapshot() throws(NetworkAdapterError) -> ValidatedAccessSnapshot {
        guard let snapshot = optionalDraftAccessSnapshot() else {
            let message = "Both Cloudflare Access Team Domain and Audience (AUD) are required."
            lastError = HostErrorNotice(area: .tunnel, message: message)
            throw .connectionFailed(message)
        }
        return snapshot
    }

    private func syncAccessDraftFields(from snapshot: ValidatedAccessSnapshot?) {
        cloudflareState.accessTeamDomain = snapshot?.teamDomain ?? ""
        cloudflareState.accessAudience = snapshot?.audience ?? ""
        cloudflareState.accessAllowedEmails = snapshot?.allowedEmails.joined(separator: ", ") ?? ""
    }

    private func persistUpdatedCloudflareAccessPolicy(_ snapshot: ValidatedAccessSnapshot) {
        guard let store = cloudflareConfigStore else {
            return
        }
        var existing = (try? store.loadConfig()) ?? HostCloudflareNamedConfig(
            hostname: cloudflareState.namedHostname,
            loopbackPort: cloudflareState.loopbackPort ?? HostDualWebSocketServer.defaultLoopbackPort
        )
        existing.accessTeamDomain = snapshot.teamDomain
        existing.accessAudience = snapshot.audience
        existing.accessAllowedEmails = snapshot.allowedEmails
        try? store.saveConfigOnly(existing)
    }
}
