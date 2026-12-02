import Foundation
import NetworkAdapters
import TransportCore

struct PendingQuickTunnelApprovalPrompt: Equatable, Sendable {
    let attemptID: UUID
    let clientName: String
    let shortAuthenticationString: String
}

struct PendingQuickTunnelApprovalWaiter {
    let attemptID: UUID
    let continuation: CheckedContinuation<Bool, Never>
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
    var quickTunnelGuard = QuickTunnelGuard(isEnabled: false, requiresHostApproval: true, maxIdleSeconds: 1800)
    var quickTunnelExpiresAtUnixSeconds: Int64?
    var pendingQuickTunnelApproval: PendingQuickTunnelApprovalPrompt?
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
        let resolvedPolicy: CloudflareAccessPolicy? = if let accessPolicy {
            accessPolicy
        } else {
            try draftCloudflareAccessPolicy()
        }
        let validator: CloudflareAccessJWKSValidator? = if let resolvedPolicy {
            try CloudflareAccessJWKSValidator(
                policy: resolvedPolicy,
                fetcher: cloudflareJWKSFetcher,
                clock: clock
            )
        } else {
            nil
        }

        await stopCloudflareTunnel()
        let wsServer = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .namedTunnel(accessValidator: validator),
            clock: clock
        )
        let boundPort = try await wsServer.listen(port: loopbackPort)
        let route: TransportRoute
        do throws(NetworkAdapterError) {
            if let supervisor = cloudflaredSupervisor {
                route = try await supervisor.startNamedTunnel(
                    hostname: resolvedHost,
                    tunnelToken: resolvedToken
                )
            } else {
                route = .cloudflareNamedTunnel(hostname: resolvedHost)
            }
        } catch {
            await wsServer.stop()
            lastErrorMessage = "\(error)"
            throw error
        }

        dualWebSocketServer = wsServer
        cloudflareState.namedHostname = resolvedHost
        cloudflareState.tunnelTokenDraft = resolvedToken
        cloudflareState.activeRoute = route
        cloudflareState.loopbackPort = boundPort
        cloudflareState.isQuickTunnelEnabled = false
        cloudflareState.quickTunnelExpiresAtUnixSeconds = nil
        cloudflareState.statusSummary = "Named: \(resolvedHost)"
        persistNamedTunnelDraft(hostname: resolvedHost, loopbackPort: loopbackPort, token: resolvedToken)
        return route
    }

    @discardableResult
    func setQuickTunnelEnabled(
        _ enabled: Bool,
        loopbackPort: UInt16 = 0
    ) async throws(NetworkAdapterError) -> TransportRoute? {
        guard enabled else {
            await stopCloudflareTunnel()
            return nil
        }
        guard isHosting, let arbiter = sessionArbiter else {
            throw .connectionClosed
        }
        guard let supervisor = cloudflaredSupervisor else {
            throw .cloudflaredUnavailable("cloudflared supervisor is not configured")
        }
        await stopCloudflareTunnel()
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
        let boundPort = try await wsServer.listen(port: loopbackPort)
        let route: TransportRoute
        do throws(NetworkAdapterError) {
            route = try await supervisor.startQuickTunnel(localPort: boundPort, policyGuard: policyGuard)
        } catch {
            await wsServer.stop()
            lastErrorMessage = "\(error)"
            throw error
        }

        dualWebSocketServer = wsServer
        cloudflareState.quickTunnelGuard = policyGuard
        cloudflareState.isQuickTunnelEnabled = true
        cloudflareState.activeRoute = route
        cloudflareState.loopbackPort = boundPort
        cloudflareState.quickTunnelExpiresAtUnixSeconds = startedAt + policyGuard.maxIdleSeconds
        cloudflareState.statusSummary = "Quick: \(route.canonicalString)"
        scheduleQuickTunnelExpiryWatch(startedAt: startedAt, maxIdleSeconds: policyGuard.maxIdleSeconds)
        return route
    }

    func stopCloudflareTunnel() async {
        quickTunnelExpiryTask?.cancel()
        quickTunnelExpiryTask = nil
        resolvePendingQuickTunnelApproval(false)
        await cloudflaredSupervisor?.stop()
        await dualWebSocketServer?.stop()
        dualWebSocketServer = nil
        if activeTransportKind.isCloudflareTunnel,
           let sessionID = activeSessionID {
            await inputEngine.endSession(sessionID, reason: .disconnect)
            await captureCoordinator.stop(ownerID: sessionID)
            clearActiveSessionState()
        }
        cloudflareState.activeRoute = nil
        cloudflareState.loopbackPort = nil
        cloudflareState.isQuickTunnelEnabled = false
        cloudflareState.quickTunnelExpiresAtUnixSeconds = nil
        cloudflareState.statusSummary = "Off"
    }

    func approveQuickTunnelPairing() {
        resolvePendingQuickTunnelApproval(true)
    }

    func denyQuickTunnelPairing() {
        resolvePendingQuickTunnelApproval(false)
    }

    func awaitQuickTunnelApproval(_ request: QuickTunnelApprovalRequest) async -> Bool {
        defer {
            cancelledQuickTunnelApprovalAttempts.remove(request.attemptID)
        }
        guard !Task.isCancelled else {
            return false
        }
        resolvePendingQuickTunnelApproval(false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if cancelledQuickTunnelApprovalAttempts.remove(request.attemptID) != nil || Task.isCancelled {
                    continuation.resume(returning: false)
                    return
                }
                cloudflareState.pendingQuickTunnelApproval = PendingQuickTunnelApprovalPrompt(
                    attemptID: request.attemptID,
                    clientName: request.peerName,
                    shortAuthenticationString: request.shortAuthenticationString
                )
                quickTunnelApprovalWaiter = PendingQuickTunnelApprovalWaiter(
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

    private func resolvePendingQuickTunnelApproval(_ approved: Bool) {
        cloudflareState.pendingQuickTunnelApproval = nil
        if let waiter = quickTunnelApprovalWaiter {
            quickTunnelApprovalWaiter = nil
            waiter.continuation.resume(returning: approved)
        }
    }

    private func draftCloudflareAccessPolicy() throws(NetworkAdapterError) -> CloudflareAccessPolicy? {
        let domain = cloudflareState.accessTeamDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        let audience = cloudflareState.accessAudience.trimmingCharacters(in: .whitespacesAndNewlines)
        let emails = Self.parseTailscalePolicyFilterEntries(cloudflareState.accessAllowedEmails)
        if domain.isEmpty, audience.isEmpty, emails.isEmpty {
            return nil
        }
        guard !domain.isEmpty, !audience.isEmpty else {
            let message = "Both Cloudflare Access Team Domain and Audience (AUD) are required."
            lastErrorMessage = message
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

    private func scheduleQuickTunnelExpiryWatch(startedAt: Int64, maxIdleSeconds: Int64) {
        quickTunnelExpiryTask?.cancel()
        quickTunnelExpiryTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.cloudflareState.isQuickTunnelEnabled else {
                    return
                }
                let elapsed = self.clock() - startedAt
                if elapsed >= maxIdleSeconds, self.activeSessionID == nil {
                    await self.stopCloudflareTunnel()
                    return
                }
                let remaining = max(1, min(maxIdleSeconds - elapsed, 15))
                try? await Task.sleep(for: .seconds(remaining))
            }
        }
    }
}
