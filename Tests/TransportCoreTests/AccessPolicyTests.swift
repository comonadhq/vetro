import Testing
@testable import TransportCore

@Suite("Cloudflare Access, Tailscale Peer, and Quick Tunnel Security Policies")
struct AccessPolicyTests {
    @Test("Cloudflare Access policy accepts valid claims and rejects bad issuer, audience, expiry, or email")
    func cloudflareAccessValidation() throws {
        let policy = CloudflareAccessPolicy(
            teamDomain: "comonad.cloudflareaccess.com",
            requiredAudience: "aud-vetro-mac",
            allowedEmails: ["Alex@Comonad.co.uk"],
            allowedClockSkewSeconds: 30
        )

        let valid = CloudflareAccessClaims(
            issuer: "https://comonad.cloudflareaccess.com",
            audiences: ["aud-vetro-mac"],
            expiresAtUnixSeconds: 2000,
            notBeforeUnixSeconds: 1000,
            email: "alex@comonad.co.uk"
        )
        try policy.validate(claims: valid, nowUnixSeconds: 1500)

        let expired = CloudflareAccessClaims(
            issuer: valid.issuer,
            audiences: valid.audiences,
            expiresAtUnixSeconds: 1400,
            email: valid.email
        )
        #expect(throws: AccessPolicyError.tokenExpired) {
            try policy.validate(claims: expired, nowUnixSeconds: 1500)
        }

        let wrongAudience = CloudflareAccessClaims(
            issuer: valid.issuer,
            audiences: ["other-aud"],
            expiresAtUnixSeconds: 2000,
            email: valid.email
        )
        #expect(throws: AccessPolicyError.audienceMismatch) {
            try policy.validate(claims: wrongAudience, nowUnixSeconds: 1500)
        }

        let wrongEmail = CloudflareAccessClaims(
            issuer: valid.issuer,
            audiences: valid.audiences,
            expiresAtUnixSeconds: 2000,
            email: "intruder@example.com"
        )
        #expect(throws: AccessPolicyError.emailNotAllowed("intruder@example.com")) {
            try policy.validate(claims: wrongEmail, nowUnixSeconds: 1500)
        }
    }

    @Test("A team domain with capital letters gives the issuer in small letters", arguments: [
        "Team.CloudflareAccess.com", "HTTPS://team.cloudflareaccess.com/"
    ])
    func teamDomainWithCapitalLettersGivesTheIssuerInSmallLetters(domain: String) {
        let policy = CloudflareAccessPolicy(teamDomain: domain, requiredAudience: "aud")
        #expect(policy.expectedIssuer == "https://team.cloudflareaccess.com")
    }

    @Test("Tailscale peer policy denies offline peers, empty allowlists, and unapproved logins")
    func tailscalePeerPolicyEnforcement() throws {
        let alice = TailscalePeerIdentity(
            nodeID: "node-1",
            loginName: "Alice@Example.com",
            tags: ["tag:personal"],
            isOnline: true
        )
        try TailscalePeerPolicy.allowedLogins(["alice@example.com"]).authorize(alice)
        try TailscalePeerPolicy.allowedTags(["tag:personal"]).authorize(alice)

        #expect(throws: AccessPolicyError.tailscalePeerDenied) {
            try TailscalePeerPolicy.allowedLogins([]).authorize(alice)
        }

        let offlineAlice = TailscalePeerIdentity(nodeID: "node-1", loginName: "alice@example.com", isOnline: false)
        #expect(throws: AccessPolicyError.tailscalePeerOffline) {
            try TailscalePeerPolicy.anyOnlineTailnetPeer.authorize(offlineAlice)
        }
    }

    @Test("QuickTunnelGuard defaults off and enforces idle expiration when enabled")
    func quickTunnelGuardDefaultsOffAndExpires() throws {
        let defaultGuard = QuickTunnelGuard()
        #expect(defaultGuard.isEnabled == false)
        #expect(defaultGuard.requiresHostApproval == true)
        #expect(throws: AccessPolicyError.quickTunnelDisabled) {
            try defaultGuard.validateActive(startedAtUnixSeconds: 1000, nowUnixSeconds: 1010)
        }

        let enabledGuard = QuickTunnelGuard(isEnabled: true, maxIdleSeconds: 600)
        try enabledGuard.validateActive(startedAtUnixSeconds: 1000, nowUnixSeconds: 1599)
        #expect(throws: AccessPolicyError.quickTunnelExpired) {
            try enabledGuard.validateActive(startedAtUnixSeconds: 1000, nowUnixSeconds: 1600)
        }
    }
}
