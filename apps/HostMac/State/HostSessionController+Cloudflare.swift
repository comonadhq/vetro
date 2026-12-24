import Foundation
import NetworkAdapters
import TransportCore

struct PendingQuickTunnelApprovalPrompt: Equatable, Sendable {
    let attemptID: UUID
    let clientName: String
    let shortAuthenticationString: String
}

struct PendingQuickTunnelApprovalWaiter {
    let ticketID: Data
    let attemptID: UUID
    let continuation: CheckedContinuation<Bool, Never>
}

struct CloudflareSignOutConfirmation: Equatable, Sendable {
    let hostname: String
    let pairedCount: Int

    var message: String {
        switch pairedCount {
        case 0:
            "This Mac stops its Cloudflare tunnel and deletes its Cloudflare sign-in."
        case 1:
            "Your 1 paired device stays paired. It can connect on your network or through Tailscale."
        default:
            "Your \(pairedCount) paired devices stay paired. They can connect on your network or through Tailscale."
        }
    }
}

struct HostCloudflareState: Equatable, Sendable {
    var activeRoute: TransportRoute?
    var loopbackPort: UInt16?
    var statusSummary = "Off"
    var namedHostname = ""
    var tunnelTokenDraft = ""
    var accessTeamDomain = ""
    var accessAudience = ""
    var accessAllowedEmails = ""
    var isQuickTunnelEnabled = false
    var hasTemporaryTunnel = false
    var quickTunnelGuard = QuickTunnelGuard(isEnabled: false, requiresHostApproval: true, maxIdleSeconds: 1800)
    var quickTunnelExpiresAtUnixSeconds: Int64?
    var pendingQuickTunnelApproval: PendingQuickTunnelApprovalPrompt?
    var signInState: CloudflareSignInState = .signedOut
    var signOutConfirmation: CloudflareSignOutConfirmation?
    var savedLocalTunnelSummary: CloudflareManagedTunnelSummary?
}

extension HostSessionController {
    func loadSavedCloudflareDraft() {
        guard let store = cloudflareConfigStore else {
            return
        }
        if let config = try? store.loadConfig() {
            cloudflareState.namedHostname = config.hostname
            cloudflareState.accessTeamDomain = config.accessTeamDomain
            cloudflareState.accessAudience = config.accessAudience
            cloudflareState.accessAllowedEmails = config.accessAllowedEmails.sorted().joined(separator: ", ")
            if let summary = config.managedTunnelSummary, (try? store.loadLocalCredentials()) != nil {
                cloudflareState.savedLocalTunnelSummary = summary
            }
        }
        if let token = try? store.loadTunnelToken() {
            cloudflareState.tunnelTokenDraft = token
        }
    }

    @discardableResult
    func startCloudflareNamedTunnel(
        hostname: String? = nil,
        tunnelToken: String? = nil,
        loopbackPort: UInt16 = HostDualWebSocketServer.defaultLoopbackPort,
        accessPolicy: CloudflareAccessPolicy? = nil
    ) async throws(NetworkAdapterError) -> TransportRoute {
        guard isHosting, let arbiter = sessionArbiter else {
            throw .connectionClosed
        }
        let resolvedHost = (hostname ?? cloudflareState.namedHostname)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedToken = (tunnelToken ?? cloudflareState.tunnelTokenDraft)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !resolvedHost.isEmpty else {
            throw .connectionFailed("Cloudflare Named Tunnel hostname is required.")
        }
        guard !resolvedToken.isEmpty else {
            throw .connectionFailed("Cloudflare Tunnel token is required.")
        }
        try requireTunnelAddress(resolvedHost)
        let validator = try makeNamedTunnelValidator(accessPolicy: accessPolicy)
        let (startEpoch, startHostingEpoch) = try await beginCloudflareTransition()
        let wsServer = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .namedTunnel(accessValidator: validator),
            clock: clock
        )
        dualWebSocketServer = wsServer
        cloudflareState.hasTemporaryTunnel = true
        let boundPort: UInt16
        let route: TransportRoute
        do throws(NetworkAdapterError) {
            boundPort = try await wsServer.listen(port: loopbackPort)
            guard isHosting, hostingEpoch == startHostingEpoch, cloudflareEpoch == startEpoch else {
                throw .connectionClosed
            }
            if let supervisor = cloudflaredSupervisor {
                await configureCloudflaredSupervisorCallbacks(on: supervisor)
                route = try await supervisor.startNamedTunnel(
                    hostname: resolvedHost,
                    tunnelToken: resolvedToken,
                    startEpoch: startEpoch
                )
            } else {
                route = .cloudflareNamedTunnel(hostname: resolvedHost)
            }
            guard isHosting, hostingEpoch == startHostingEpoch, cloudflareEpoch == startEpoch else {
                throw .connectionClosed
            }
        } catch {
            await cleanupFailedCloudflareStart(wsServer: wsServer, startEpoch: startEpoch, error: error)
            throw error
        }

        cloudflareState.namedHostname = resolvedHost
        cloudflareState.tunnelTokenDraft = resolvedToken
        cloudflareState.activeRoute = route
        cloudflareState.loopbackPort = boundPort
        cloudflareState.isQuickTunnelEnabled = false
        cloudflareState.quickTunnelExpiresAtUnixSeconds = nil
        cloudflareState.statusSummary = "Named: \(resolvedHost)"
        cloudflareState.signInState = .signedOut
        cloudflareState.savedLocalTunnelSummary = nil
        persistNamedTunnelDraft(hostname: resolvedHost, loopbackPort: loopbackPort, token: resolvedToken)
        await renewStaleQRCodeOffer()
        return route
    }

    private func requireTunnelAddress(_ hostname: String) throws(NetworkAdapterError) {
        guard (try? TransportRoute.parse("cf://\(hostname)")) != nil else {
            lastError = HostErrorNotice(
                area: .tunnel,
                message: "This address is not correct. Use an address such as mac.example.com."
            )
            throw .connectionFailed("The Cloudflare tunnel address is not correct.")
        }
    }

    @discardableResult
    func setQuickTunnelEnabled(
        _ enabled: Bool,
        loopbackPort: UInt16 = 0
    ) async throws(NetworkAdapterError) -> TransportRoute? {
        guard enabled else {
            await stopCloudflareTunnel()
            await reconcileSharing()
            return nil
        }
        guard isHosting, let arbiter = sessionArbiter else { throw .connectionClosed }
        guard let supervisor = cloudflaredSupervisor else {
            throw .cloudflaredUnavailable("cloudflared supervisor is not configured")
        }
        let (startEpoch, startHostingEpoch) = try await beginCloudflareTransition()
        let policyGuard = QuickTunnelGuard(
            isEnabled: true,
            requiresHostApproval: true,
            maxIdleSeconds: cloudflareState.quickTunnelGuard.maxIdleSeconds
        )
        let startedAt = clock()
        let wsServer = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .quickTunnel(guard: policyGuard, startedAtUnixSeconds: startedAt),
            clock: clock
        )
        dualWebSocketServer = wsServer
        cloudflareState.hasTemporaryTunnel = true
        let boundPort: UInt16
        let route: TransportRoute
        let authoritativeExpiresAt: Int64?
        do throws(NetworkAdapterError) {
            await wsServer.setQuickTunnelExpiryProvider { await supervisor.quickTunnelExpiresAtUnixSeconds }
            boundPort = try await wsServer.listen(port: loopbackPort)
            try ensureCloudflareStartCurrent(startEpoch: startEpoch, startHostingEpoch: startHostingEpoch)
            await configureCloudflaredSupervisorCallbacks(on: supervisor)
            route = try await supervisor.startQuickTunnel(
                localPort: boundPort,
                policyGuard: policyGuard,
                startedAtUnixSeconds: startedAt,
                startEpoch: startEpoch
            )
            authoritativeExpiresAt = await supervisor.quickTunnelExpiresAtUnixSeconds
            try ensureCloudflareStartCurrent(startEpoch: startEpoch, startHostingEpoch: startHostingEpoch)
        } catch {
            await cleanupFailedCloudflareStart(wsServer: wsServer, startEpoch: startEpoch, error: error)
            throw error
        }

        cloudflareState.quickTunnelGuard = policyGuard
        cloudflareState.isQuickTunnelEnabled = true
        cloudflareState.activeRoute = route
        cloudflareState.loopbackPort = boundPort
        cloudflareState.quickTunnelExpiresAtUnixSeconds = authoritativeExpiresAt
        cloudflareState.statusSummary = "Quick: \(route.canonicalString)"
        return route
    }

    func beginCloudflareTransition() async throws(NetworkAdapterError) -> (UInt64, UInt64) {
        clearError(in: .tunnel)
        cloudflareEpoch &+= 1
        let startEpoch = cloudflareEpoch
        let startHostingEpoch = hostingEpoch
        await tearDownCloudflareTunnel(forEpoch: startEpoch)
        try ensureCloudflareStartCurrent(startEpoch: startEpoch, startHostingEpoch: startHostingEpoch)
        return (startEpoch, startHostingEpoch)
    }

    func ensureCloudflareStartCurrent(
        startEpoch: UInt64,
        startHostingEpoch: UInt64
    ) throws(NetworkAdapterError) {
        guard isHosting, hostingEpoch == startHostingEpoch, cloudflareEpoch == startEpoch else {
            throw .connectionClosed
        }
    }

    var isQuickTunnelInUse: Bool {
        manualSASWaiter != nil
            || quickTunnelApprovalWaiter != nil
            || (activeSessionID != nil && activeTransportKind == .cloudflareQuickTunnel)
    }

    func recordQuickTunnelSessionActivity() async {
        let activityEpoch = cloudflareEpoch
        await cloudflaredSupervisor?.recordQuickTunnelActivity()
        await dualWebSocketServer?.recordQuickTunnelActivity()
        let refreshedExpiry = await cloudflaredSupervisor?.quickTunnelExpiresAtUnixSeconds
        if cloudflareEpoch == activityEpoch, cloudflareState.isQuickTunnelEnabled {
            cloudflareState.quickTunnelExpiresAtUnixSeconds = refreshedExpiry
        }
    }

    func handleQuickTunnelExpired(epoch: UInt64?) async {
        guard cloudflareState.isQuickTunnelEnabled else {
            return
        }
        if let epoch, cloudflareEpoch != epoch {
            return
        }
        cloudflareEpoch &+= 1
        let teardownEpoch = cloudflareEpoch
        await tearDownCloudflareTunnel(forEpoch: teardownEpoch)
        await reconcileSharing()
    }

    func handleCloudflaredUnexpectedExit(epoch: UInt64?, status: Int32) async {
        if let epoch, cloudflareEpoch != epoch {
            return
        }
        let wasSignedInRunning = if case .running = cloudflareState.signInState {
            true
        } else {
            false
        }
        cloudflareEpoch &+= 1
        let teardownEpoch = cloudflareEpoch
        await tearDownCloudflareTunnel(forEpoch: teardownEpoch)
        guard cloudflareEpoch == teardownEpoch else {
            return
        }
        cloudflareState.statusSummary = "Failed"
        if wasSignedInRunning {
            cloudflareState.signInState = .failed(.tunnelStartFailed)
        }
        lastError = HostErrorNotice(
            area: .tunnel,
            message: "The Cloudflare tunnel stopped. Start it again.",
            cause: NetworkAdapterError.cloudflaredUnavailable("exit status \(status)")
        )
        await reconcileSharing()
    }

    func configureCloudflaredSupervisorCallbacks(on supervisor: CloudflaredSupervisor) async {
        await supervisor.setQuickTunnelActivityChecker { [weak self] in
            await MainActor.run { self?.isQuickTunnelInUse ?? false }
        }
        await supervisor.setQuickTunnelExpiryHandler { [weak self] expiredEpoch in
            await self?.handleQuickTunnelExpired(epoch: expiredEpoch)
        }
        await supervisor.setUnexpectedExitHandler { [weak self] exitedEpoch, status in
            await self?.handleCloudflaredUnexpectedExit(epoch: exitedEpoch, status: status)
        }
    }

    func stopNetwork() async {
        let localServer = server
        async let localStop: Void? = localServer?.stop()
        async let tunnelStop: Void = stopCloudflareTunnel()
        _ = await (localStop, tunnelStop)
    }

    func stopCloudflareTunnel() async {
        cloudflareSignInAttemptID = nil
        cloudflareSignInOwnedStartEpoch = nil
        cloudflareSignInTask?.cancel()
        cloudflareEpoch &+= 1
        let stopEpoch = cloudflareEpoch
        resetActiveOrPendingCloudflareSignInState()
        await tearDownCloudflareTunnel(forEpoch: stopEpoch)
        if cloudflareEpoch == stopEpoch, cloudflareSignInAttemptID == nil {
            resetActiveOrPendingCloudflareSignInState()
        }
    }

    private func resetActiveOrPendingCloudflareSignInState() {
        switch cloudflareState.signInState {
        case .running, .awaitingBrowserSignIn, .provisioningTunnel:
            cloudflareState.signInState = .signedOut
        case .signedOut, .failed:
            break
        }
    }

    func tearDownCloudflareTunnel(forEpoch targetEpoch: UInt64) async {
        resolvePendingQuickTunnelApproval(false)
        let existingServer = dualWebSocketServer
        dualWebSocketServer = nil
        cloudflareState.hasTemporaryTunnel = false
        async let serverStop: Void? = existingServer?.stop()
        async let tunnelStop: Void? = cloudflaredSupervisor?.stop(minimumEpoch: targetEpoch)
        _ = await (serverStop, tunnelStop)
        guard cloudflareEpoch == targetEpoch else {
            return
        }
        if activeTransportKind.isCloudflareTunnel,
           let sessionID = activeSessionID {
            stopTunnelCongestionSampler()
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(sessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
            guard cloudflareEpoch == targetEpoch else {
                return
            }
        }
        cloudflareState.activeRoute = nil
        cloudflareState.loopbackPort = nil
        cloudflareState.isQuickTunnelEnabled = false
        cloudflareState.quickTunnelExpiresAtUnixSeconds = nil
        cloudflareState.statusSummary = "Off"
        if case .running = cloudflareState.signInState {
            cloudflareState.signInState = .signedOut
        }
    }

    func cleanupFailedCloudflareStart(
        wsServer: HostDualWebSocketServer,
        startEpoch: UInt64,
        error: NetworkAdapterError
    ) async {
        if dualWebSocketServer === wsServer {
            dualWebSocketServer = nil
            cloudflareState.hasTemporaryTunnel = false
        }
        await wsServer.stop()
        if cloudflareEpoch == startEpoch {
            lastError = .cloudflareStartFailure(error)
        }
        await reconcileSharing()
    }

    func approveQuickTunnelPairing(attemptID: UUID) {
        guard let waiter = quickTunnelApprovalWaiter, waiter.attemptID == attemptID else {
            return
        }
        resolvePendingQuickTunnelApproval(waiter.ticketID == activePairingOffer?.ticket.ticketID)
    }

    func denyQuickTunnelPairing(attemptID: UUID) {
        guard quickTunnelApprovalWaiter?.attemptID == attemptID else {
            return
        }
        resolvePendingQuickTunnelApproval(false)
    }

    func awaitQuickTunnelApproval(_ request: QuickTunnelApprovalRequest) async -> Bool {
        defer {
            cancelledQuickTunnelApprovalAttempts.remove(request.attemptID)
        }
        guard activePairingOffer?.ticket.ticketID == request.ticketID, !Task.isCancelled else {
            return false
        }
        resolvePendingQuickTunnelApproval(false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if cancelledQuickTunnelApprovalAttempts.remove(request.attemptID) != nil
                    || Task.isCancelled
                    || activePairingOffer?.ticket.ticketID != request.ticketID {
                    continuation.resume(returning: false)
                    return
                }
                cloudflareState.pendingQuickTunnelApproval = PendingQuickTunnelApprovalPrompt(
                    attemptID: request.attemptID,
                    clientName: request.peerName,
                    shortAuthenticationString: request.shortAuthenticationString
                )
                quickTunnelApprovalWaiter = PendingQuickTunnelApprovalWaiter(
                    ticketID: request.ticketID,
                    attemptID: request.attemptID,
                    continuation: continuation
                )
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelQuickTunnelApproval(attemptID: request.attemptID)
            }
        }
    }

    private func cancelQuickTunnelApproval(attemptID: UUID) {
        if let waiter = quickTunnelApprovalWaiter, waiter.attemptID == attemptID {
            resolvePendingQuickTunnelApproval(false)
        } else {
            cancelledQuickTunnelApprovalAttempts.insert(attemptID)
        }
    }

    func resolvePendingQuickTunnelApproval(_ approved: Bool) {
        cloudflareState.pendingQuickTunnelApproval = nil
        if let waiter = quickTunnelApprovalWaiter {
            quickTunnelApprovalWaiter = nil
            if !approved,
               var offer = activePairingOffer,
               offer.manualCodeCheck == .approved(attemptID: waiter.attemptID) {
                offer.manualCodeCheck = .denied
                activePairingOffer = offer
            }
            waiter.continuation.resume(returning: approved)
        }
    }

    func makeNamedTunnelValidator(
        accessPolicy: CloudflareAccessPolicy?
    ) throws(NetworkAdapterError) -> CloudflareAccessJWKSValidator? {
        let resolvedPolicy: CloudflareAccessPolicy? = if let accessPolicy {
            accessPolicy
        } else {
            try draftCloudflareAccessPolicy()
        }
        guard let resolvedPolicy else {
            return nil
        }
        do throws(NetworkAdapterError) {
            return try CloudflareAccessJWKSValidator(
                policy: resolvedPolicy,
                fetcher: cloudflareJWKSFetcher,
                clock: clock
            )
        } catch {
            let message = "This Team Domain is not correct. Use a domain such as team.cloudflareaccess.com."
            lastError = HostErrorNotice(area: .tunnel, message: message)
            throw error
        }
    }

    func draftCloudflareAccessPolicy() throws(NetworkAdapterError) -> CloudflareAccessPolicy? {
        let domain = cloudflareState.accessTeamDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        let audience = cloudflareState.accessAudience.trimmingCharacters(in: .whitespacesAndNewlines)
        let emails = Self.parseTailscalePolicyFilterEntries(cloudflareState.accessAllowedEmails)
        if domain.isEmpty, audience.isEmpty, emails.isEmpty {
            return nil
        }
        guard !domain.isEmpty, !audience.isEmpty else {
            let message = Self.accessValuesMissingMessage
            lastError = HostErrorNotice(area: .tunnel, message: message)
            throw .connectionFailed(message)
        }
        return CloudflareAccessPolicy(
            teamDomain: domain,
            requiredAudience: audience,
            allowedEmails: emails.isEmpty ? nil : emails
        )
    }

    private func persistNamedTunnelDraft(hostname: String, loopbackPort: UInt16, token: String) {
        guard let store = cloudflareConfigStore else {
            return
        }
        let emails = Array(Self.parseTailscalePolicyFilterEntries(cloudflareState.accessAllowedEmails)).sorted()
        let config = HostCloudflareNamedConfig(
            hostname: hostname,
            loopbackPort: loopbackPort,
            accessTeamDomain: cloudflareState.accessTeamDomain.trimmingCharacters(in: .whitespacesAndNewlines),
            accessAudience: cloudflareState.accessAudience.trimmingCharacters(in: .whitespacesAndNewlines),
            accessAllowedEmails: emails
        )
        try? store.save(config: config, tunnelToken: token)
    }
}
