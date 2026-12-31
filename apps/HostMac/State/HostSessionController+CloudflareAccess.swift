import Foundation
import NetworkAdapters
import TransportCore

struct ValidatedCloudflareAccessSnapshot {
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

extension HostSessionController {
    static let accessValuesMissingMessage =
        "Cloudflare Access needs the Team Domain and the Audience (AUD) Tag. Copy both from Cloudflare."

    static let cloudflareAccessDashboardURL = URL(string: "https://one.dash.cloudflare.com/")

    func openCloudflareAccessDashboard() {
        guard let url = Self.cloudflareAccessDashboardURL else {
            return
        }
        openURL(url)
    }

    func applyCloudflareAccessPolicy() async throws(NetworkAdapterError) {
        clearError(in: .tunnel)
        guard case .cloudflareNamedTunnel = cloudflareState.activeRoute,
              !cloudflareState.isQuickTunnelEnabled,
              let wsServer = dualWebSocketServer
        else {
            let message = "There is no Cloudflare tunnel yet. Start one, then protect it."
            lastError = HostErrorNotice(area: .tunnel, message: message)
            throw .connectionFailed(message)
        }
        let snapshot = try requiredDraftAccessSnapshot()
        let validator = try makeNamedTunnelValidator(accessPolicy: snapshot.policy)
        cloudflareAccessApplyGeneration &+= 1
        let applyGeneration = cloudflareAccessApplyGeneration
        let applyEpoch = cloudflareEpoch
        let applyHostingEpoch = hostingEpoch
        let preApplySessionID: UUID? = activeTransportKind == .cloudflareNamedTunnel ? activeSessionID : nil
        await wsServer.setRouteMode(.namedTunnel(accessValidator: validator), generation: applyGeneration)
        try ensureAccessApplyCurrent(
            generation: applyGeneration,
            epoch: applyEpoch,
            hostingEpoch: applyHostingEpoch,
            wsServer: wsServer
        )
        if let preApplySessionID, activeSessionID == preApplySessionID {
            stopTunnelCongestionSampler()
            let revokedGrant = clearActiveSessionState()
            await retireSessionSurface(preApplySessionID, releaseInputReason: .disconnect, revokedGrant: revokedGrant)
            try ensureAccessApplyCurrent(
                generation: applyGeneration,
                epoch: applyEpoch,
                hostingEpoch: applyHostingEpoch,
                wsServer: wsServer
            )
        }
        cloudflareState.isAccessApplied = true
        try persistUpdatedCloudflareAccessPolicy(snapshot)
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

    private func ensureAccessApplyCurrent(
        generation: UInt64,
        epoch: UInt64,
        hostingEpoch expectedHostingEpoch: UInt64,
        wsServer: HostDualWebSocketServer
    ) throws(NetworkAdapterError) {
        guard cloudflareAccessApplyGeneration == generation,
              cloudflareEpoch == epoch,
              hostingEpoch == expectedHostingEpoch,
              dualWebSocketServer === wsServer
        else {
            throw .connectionClosed
        }
    }

    func optionalDraftAccessSnapshot() throws(NetworkAdapterError) -> ValidatedCloudflareAccessSnapshot? {
        guard let policy = try draftCloudflareAccessPolicy() else {
            return nil
        }
        let domain = cloudflareState.accessTeamDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        let audience = cloudflareState.accessAudience.trimmingCharacters(in: .whitespacesAndNewlines)
        let emails = Array(Self.parseTailscalePolicyFilterEntries(cloudflareState.accessAllowedEmails)).sorted()
        return ValidatedCloudflareAccessSnapshot(
            teamDomain: domain,
            audience: audience,
            allowedEmails: emails,
            policy: policy
        )
    }

    func requiredDraftAccessSnapshot() throws(NetworkAdapterError) -> ValidatedCloudflareAccessSnapshot {
        guard let snapshot = try optionalDraftAccessSnapshot() else {
            let message = Self.accessValuesMissingMessage
            lastError = HostErrorNotice(area: .tunnel, message: message)
            throw .connectionFailed(message)
        }
        return snapshot
    }

    func syncAccessDraftFields(from snapshot: ValidatedCloudflareAccessSnapshot?) {
        cloudflareState.accessTeamDomain = snapshot?.teamDomain ?? ""
        cloudflareState.accessAudience = snapshot?.audience ?? ""
        cloudflareState.accessAllowedEmails = snapshot?.allowedEmails.joined(separator: ", ") ?? ""
    }

    func buildLocalTunnelValidator(
        for accessSnapshot: ValidatedCloudflareAccessSnapshot?
    ) throws(NetworkAdapterError) -> CloudflareAccessJWKSValidator? {
        guard let accessSnapshot else {
            return nil
        }
        do throws(NetworkAdapterError) {
            return try makeNamedTunnelValidator(accessPolicy: accessSnapshot.policy)
        } catch {
            cloudflareState.signInState = .failed(.tunnelStartFailed)
            throw error
        }
    }

    func persistUpdatedCloudflareAccessPolicy(
        _ snapshot: ValidatedCloudflareAccessSnapshot
    ) throws(NetworkAdapterError) {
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
        do throws(NetworkAdapterError) {
            try store.saveConfigOnly(existing)
        } catch {
            lastError = HostErrorNotice(
                area: .tunnel,
                message: HostKeychainProblem.protection.message
            )
            throw error
        }
    }
}
