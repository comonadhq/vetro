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
            "The Mac does not know this device. Pair it again."
        case .hostIdentityMismatch:
            """
            Another Mac answers at this address, or Vetro on the Mac is new. Open Devices in Vetro on the Mac and \
            look for this device.
            """
        case .cloudflareAccessSignInRequired:
            "Cloudflare needs a sign-in. Open Cloudflare Sign-In in Mac Details."
        case .cloudflareAccessDenied:
            "Cloudflare does not let you in. Ask the owner of the address for access."
        case .quickTunnelApprovalDenied:
            "The Mac did not accept the request. Try again and accept it on the Mac."
        }
    }
}

extension RouteUnreachableReason {
    var localizedDetail: LocalizedStringResource {
        switch self {
        case .tailnetNodeNotRunning:
            "Tailscale is off on this device. Open Settings, then Tailscale."
        case let .hostResolutionFailed(host):
            "No Mac answers at \(host). Make sure that the Mac is awake and on the same network."
        case .timedOut:
            "The Mac did not answer in time. Make sure that it is awake."
        case .tailscaleLocalAPIUnavailable:
            """
            The Mac could not check this device with Tailscale. Open Remote Access in Vetro on the Mac, then \
            try again.
            """
        case .hostBusy:
            "Another device controls this Mac. Try again when it is free."
        case .pairedDevicesUnreadable:
            "The Mac could not read its paired devices. Open Vetro on the Mac, then try again."
        case .differentAppVersion:
            "The two Vetro apps do not match. Update Vetro on this device and on the Mac."
        case .connectionFailed, .transportError, .dualWSSProberNotConfigured:
            "The connection failed. Check the network, then try again."
        case .connectionClosedBeforeHandshake:
            "The Mac closed the connection. Open Vetro on the Mac, then try again."
        case .cloudflareJWKSUnavailable:
            "The Mac could not check your Cloudflare sign-in. Try again in a minute."
        case .quickTunnelDisabled:
            "The Quick Tunnel is off on the Mac. Turn it on in Vetro on the Mac."
        case .quickTunnelExpired:
            "This Quick Tunnel has ended. Start a new one on the Mac, then pair again."
        case .dualWSSMediaLaneFailed:
            "The picture did not start through Cloudflare. Try again."
        case .cloudflaredUnavailable:
            "Cloudflare does not run on the Mac. Turn it on in Vetro on the Mac."
        }
    }
}

extension RouteDiagnosticResult {
    var localizedDetail: LocalizedStringResource? {
        if route.usesDualWebSocket, status == .authFailed(.hostIdentityMismatch) {
            "Update Vetro on the Mac and on this device. If this does not help, pair the Mac again."
        } else {
            status.localizedDetail
        }
    }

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
    static let otherTailscaleAccount: LocalizedStringResource = """
    This Mac allows only its own Tailscale account. Sign in to Tailscale with the account of the Mac.
    """

    var localizedDetail: LocalizedStringResource? {
        switch self {
        case .reachable:
            nil
        case let .authFailed(reason):
            reason.localizedDetail
        case .peerDeniedByHost:
            Self.otherTailscaleAccount
        case let .unreachable(reason):
            reason.localizedDetail
        }
    }

    var localizedBadgeTitle: LocalizedStringResource {
        switch self {
        case let .reachable(latencyMs):
            "Answers · \(latencyMs) ms"
        case .authFailed:
            "No Access"
        case .peerDeniedByHost:
            "No Access"
        case .unreachable(.differentAppVersion):
            "Needs Update"
        case .unreachable:
            "No Answer"
        }
    }
}
