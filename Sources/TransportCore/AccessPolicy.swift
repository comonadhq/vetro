import Foundation

public enum AccessPolicyError: Error, Equatable, Sendable {
    case issuerMismatch(expected: String, actual: String)
    case audienceMismatch
    case tokenExpired
    case tokenNotYetValid
    case emailNotAllowed(String)
    case missingEmailClaim
    case tailscalePeerOffline
    case tailscalePeerDenied
    case quickTunnelDisabled
    case quickTunnelExpired
}

public struct CloudflareAccessClaims: Equatable, Sendable {
    public let issuer: String
    public let audiences: [String]
    public let expiresAtUnixSeconds: Int64
    public let notBeforeUnixSeconds: Int64?
    public let email: String?

    public init(
        issuer: String,
        audiences: [String],
        expiresAtUnixSeconds: Int64,
        notBeforeUnixSeconds: Int64? = nil,
        email: String? = nil
    ) {
        self.issuer = issuer
        self.audiences = audiences
        self.expiresAtUnixSeconds = expiresAtUnixSeconds
        self.notBeforeUnixSeconds = notBeforeUnixSeconds
        self.email = email
    }
}

public struct CloudflareAccessPolicy: Equatable, Sendable {
    public let expectedIssuer: String
    public let requiredAudience: String
    public let allowedEmails: Set<String>?
    public let allowedClockSkewSeconds: Int64

    public init(
        teamDomain: String,
        requiredAudience: String,
        allowedEmails: Set<String>? = nil,
        allowedClockSkewSeconds: Int64 = 30
    ) {
        let normalizedTeam = teamDomain.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")).lowercased()
        if normalizedTeam.hasPrefix("https://") {
            expectedIssuer = normalizedTeam
        } else {
            expectedIssuer = "https://\(normalizedTeam)"
        }
        self.requiredAudience = requiredAudience
        self.allowedEmails = allowedEmails.map { Set($0.map { $0.lowercased() }) }
        self.allowedClockSkewSeconds = max(0, allowedClockSkewSeconds)
    }

    public func validate(claims: CloudflareAccessClaims, nowUnixSeconds: Int64) throws(AccessPolicyError) {
        guard claims.issuer == expectedIssuer else {
            throw .issuerMismatch(expected: expectedIssuer, actual: claims.issuer)
        }
        guard claims.audiences.contains(requiredAudience) else {
            throw .audienceMismatch
        }
        guard claims.expiresAtUnixSeconds > nowUnixSeconds - allowedClockSkewSeconds else {
            throw .tokenExpired
        }
        if let notBefore = claims.notBeforeUnixSeconds, notBefore > nowUnixSeconds + allowedClockSkewSeconds {
            throw .tokenNotYetValid
        }
        if let allowedEmails {
            guard let email = claims.email?.lowercased(), !email.isEmpty else {
                throw .missingEmailClaim
            }
            guard allowedEmails.contains(email) else {
                throw .emailNotAllowed(email)
            }
        }
    }
}

public struct TailscalePeerIdentity: Equatable, Sendable {
    public let nodeID: String
    public let loginName: String
    public let tags: Set<String>
    public let isOnline: Bool

    public init(nodeID: String, loginName: String, tags: Set<String> = [], isOnline: Bool) {
        self.nodeID = nodeID
        self.loginName = loginName.lowercased()
        self.tags = Set(tags.map { $0.lowercased() })
        self.isOnline = isOnline
    }
}

public enum TailscalePeerPolicy: Equatable, Sendable {
    case anyOnlineTailnetPeer
    case allowedLogins(Set<String>)
    case allowedTags(Set<String>)

    public func authorize(_ peer: TailscalePeerIdentity) throws(AccessPolicyError) {
        switch self {
        case .anyOnlineTailnetPeer:
            break
        case let .allowedLogins(logins):
            let normalized = Set(logins.map { $0.lowercased() })
            guard !normalized.isEmpty, normalized.contains(peer.loginName) else {
                throw .tailscalePeerDenied
            }
        case let .allowedTags(requiredTags):
            let normalized = Set(requiredTags.map { $0.lowercased() })
            guard !normalized.isEmpty, !peer.tags.isDisjoint(with: normalized) else {
                throw .tailscalePeerDenied
            }
        }
        guard peer.isOnline else {
            throw .tailscalePeerOffline
        }
    }
}

/// The peer gate of a Host tailnet route. It admits an untagged node of the user who signed the Host node in.
/// A tagged node is never the signer. Each tagged node and each other user passes only through `otherPeersOptIn`.
/// With no signer or a blank one, as on a route that the Host did not sign in, only the opt-in admits a peer.
public struct TailnetSignerPolicy: Equatable, Sendable {
    public let signerLoginName: String?
    public let otherPeersOptIn: TailscalePeerPolicy?

    public init(signerLoginName: String?, otherPeersOptIn: TailscalePeerPolicy? = nil) {
        self.signerLoginName = signerLoginName.flatMap { login in
            login.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : login.lowercased()
        }
        self.otherPeersOptIn = otherPeersOptIn
    }

    /// A denied peer that is also offline fails as `tailscalePeerDenied`. Only an allowed peer fails as offline.
    public func authorize(_ peer: TailscalePeerIdentity) throws(AccessPolicyError) {
        if let signerLoginName, peer.tags.isEmpty, peer.loginName == signerLoginName {
            guard peer.isOnline else {
                throw .tailscalePeerOffline
            }
            return
        }
        guard let otherPeersOptIn else {
            throw .tailscalePeerDenied
        }
        try otherPeersOptIn.authorize(peer)
    }
}

public struct QuickTunnelGuard: Equatable, Sendable {
    public static let maxIdleSeconds: Int64 = 4 * 3600

    public let isEnabled: Bool
    public let requiresHostApproval: Bool
    public let maxIdleSeconds: Int64

    public init(isEnabled: Bool = false, requiresHostApproval: Bool = true, maxIdleSeconds: Int64 = 3600) {
        self.isEnabled = isEnabled
        self.requiresHostApproval = requiresHostApproval
        self.maxIdleSeconds = min(Self.maxIdleSeconds, max(60, maxIdleSeconds))
    }

    public func validateActive(startedAtUnixSeconds: Int64, nowUnixSeconds: Int64) throws(AccessPolicyError) {
        guard isEnabled else {
            throw .quickTunnelDisabled
        }
        guard nowUnixSeconds - startedAtUnixSeconds < maxIdleSeconds else {
            throw .quickTunnelExpired
        }
    }
}
