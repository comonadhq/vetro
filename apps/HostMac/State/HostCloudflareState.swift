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
    var ownsNamedTunnel = false
    var quickTunnelGuard = QuickTunnelGuard(isEnabled: false, requiresHostApproval: true, maxIdleSeconds: 1800)
    var quickTunnelExpiresAtUnixSeconds: Int64?
    var pendingQuickTunnelApproval: PendingQuickTunnelApprovalPrompt?
    var signInState: CloudflareSignInState = .signedOut
    var signOutConfirmation: CloudflareSignOutConfirmation?
    var savedLocalTunnelSummary: CloudflareManagedTunnelSummary?
    var isAccessApplied = false

    var hasUnprotectedTunnel: Bool {
        guard case .cloudflareNamedTunnel = activeRoute else {
            return false
        }
        return !isAccessApplied
    }

    var canSignOut: Bool {
        ownsNamedTunnel && !isQuickTunnelEnabled
    }
}
