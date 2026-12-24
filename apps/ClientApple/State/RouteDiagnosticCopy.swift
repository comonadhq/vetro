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

extension RouteAuthFailureReason {
    var localizedDetail: LocalizedStringResource {
        switch self {
        case .hostRejectedClientKey:
            "Host rejected this Client key. Re-pair if this device was revoked."
        case .hostIdentityMismatch:
            "Another Mac answers at this address, or Vetro on the Mac is new. If this is your Mac, pair it again."
        case .cloudflareAccessSignInRequired:
            "Cloudflare Access sign-in is required."
        case .cloudflareAccessDenied:
            "Cloudflare Access policy denied access."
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
        case .differentAppVersion:
            "The Mac has another version of Vetro. Update Vetro on the Mac and on this device."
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

extension RouteDiagnosticResult {
    var cloudflareSignInHostname: String? {
        guard case let .cloudflareNamedTunnel(hostname) = route,
              [.authFailed(.cloudflareAccessSignInRequired), .authFailed(.cloudflareAccessDenied)].contains(status)
        else {
            return nil
        }
        return hostname
    }
}

extension RouteDiagnosticStatus {
    var localizedDetail: LocalizedStringResource? {
        switch self {
        case .reachable:
            nil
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
        case .authFailed:
            "Auth Failed"
        case .peerDeniedByHost:
            "Denied"
        case .unreachable(.differentAppVersion):
            "Needs Update"
        case .unreachable:
            "Unreachable"
        }
    }
}
