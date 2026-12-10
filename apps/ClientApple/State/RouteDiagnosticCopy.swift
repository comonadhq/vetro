import Foundation
import NetworkAdapters
import TransportCore

extension TransportRoute {
    var localizedDisplayName: LocalizedStringResource {
        switch self {
        case .localNetwork:
            "Local Network"
        case .tailnet:
            "Tailscale"
        case .cloudflareNamedTunnel:
            "Cloudflare Tunnel"
        case .cloudflareQuickTunnel:
            "Quick Tunnel"
        }
    }

    var localizedShortBadge: LocalizedStringResource {
        switch self {
        case .localNetwork:
            "LAN"
        case .tailnet:
            "Tailscale"
        case .cloudflareNamedTunnel:
            "Cloudflare"
        case .cloudflareQuickTunnel:
            "Quick Tunnel"
        }
    }
}

extension RouteDenial {
    var localizedDiagnosticReason: LocalizedStringResource {
        switch self {
        case .extraHost:
            "Free includes Tailscale for 1 Mac. Vetro Personal unlocks it for this Mac."
        case .cloudflareTunnel:
            "Vetro Personal unlocks your own Cloudflare Tunnel. Local network stays available."
        }
    }
}

extension RouteAuthFailureReason {
    var localizedDetail: LocalizedStringResource {
        switch self {
        case .hostRejectedClientKey:
            "Host rejected this Client key. Re-pair if this device was revoked."
        case let .cloudflareAccessSignInRequired(detail):
            "Cloudflare Access sign-in required: \(detail)"
        case let .cloudflareAccessDenied(detail):
            "Cloudflare Access denied: \(detail)"
        case .quickTunnelApprovalDenied:
            "Host denied Quick Tunnel Pairing approval."
        }
    }
}

extension RouteUnreachableReason {
    var localizedDetail: LocalizedStringResource {
        switch self {
        case .tailnetNodeNotRunning:
            "The tailnet node of this device is not running."
        case let .hostResolutionFailed(host):
            "Could not resolve host \(host)."
        case .timedOut:
            "Connection timed out."
        case .dualWSSProberNotConfigured:
            "Dual-WSS prober is not configured."
        case let .tailscaleLocalAPIUnavailable(detail):
            "Tailscale LocalAPI unavailable: \(detail)"
        case .hostBusy:
            "Host is busy with another active Client."
        case let .connectionFailed(detail):
            "Connection failed: \(detail)"
        case .connectionClosedBeforeHandshake:
            "Connection closed before handshake completed."
        case let .cloudflareJWKSUnavailable(detail):
            "Cloudflare Access JWKS unavailable: \(detail)"
        case .quickTunnelDisabled:
            "Host Quick Tunnel is turned off."
        case .quickTunnelExpired:
            "Host Quick Tunnel session expired."
        case let .dualWSSMediaLaneFailed(detail):
            "Dual-WSS media lane failed: \(detail)"
        case let .cloudflaredUnavailable(detail):
            "cloudflared unavailable: \(detail)"
        case let .transportError(detail):
            "Transport error: \(detail)"
        }
    }
}

extension RouteDiagnosticStatus {
    var localizedDetail: LocalizedStringResource? {
        switch self {
        case .reachable:
            nil
        case let .tierRestricted(denial):
            denial.localizedDiagnosticReason
        case let .authFailed(reason):
            reason.localizedDetail
        case let .peerDeniedByHost(detail):
            "Tailscale access denied: \(detail)"
        case let .unreachable(reason):
            reason.localizedDetail
        }
    }

    var localizedBadgeTitle: LocalizedStringResource {
        switch self {
        case let .reachable(latencyMs):
            "Reachable · \(latencyMs) ms"
        case .tierRestricted:
            "Personal"
        case .authFailed:
            "Auth Failed"
        case .peerDeniedByHost:
            "Denied"
        case .unreachable:
            "Unreachable"
        }
    }
}
