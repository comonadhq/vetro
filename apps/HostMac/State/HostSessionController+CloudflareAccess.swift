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

    func optionalDraftAccessSnapshot() -> ValidatedCloudflareAccessSnapshot? {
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
        return ValidatedCloudflareAccessSnapshot(
            teamDomain: domain,
            audience: audience,
            allowedEmails: emails,
            policy: policy
        )
    }

    func requiredDraftAccessSnapshot() throws(NetworkAdapterError) -> ValidatedCloudflareAccessSnapshot {
        guard let snapshot = optionalDraftAccessSnapshot() else {
            let message = "Both Cloudflare Access Team Domain and Audience (AUD) are required."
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
            lastError = HostErrorNotice(area: .tunnel, message: "Could not save Cloudflare Access policy to Keychain.")
            throw error
        }
    }
}
