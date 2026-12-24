import Foundation
import NetworkAdapters
import TransportCore

enum CloudflareAccessFailureReason: Equatable, Sendable {
    case signInRequired
    case policyDenied
}

enum ClientPairingError: Error, Equatable, Sendable {
    case cameraPermissionDenied
    case invalidQRCode(String)
    case invalidManualInput(LocalizedStringResource)
    case expiredPayload
    case persistenceFailed(String)
    case transportFailed(LocalizedStringResource)
    case tailnetPeerDenied
    case tierLimitReached
    case routeNeedsPersonal(RouteDenial)
    case cloudflareAccessRequired(hostname: String, reason: CloudflareAccessFailureReason)
    case hostAppOutdated
    case clientAppOutdated

    var userMessage: LocalizedStringResource {
        switch self {
        case .cameraPermissionDenied:
            "Vetro needs the camera to scan the code. Allow Camera for Vetro in Settings."
        case .invalidQRCode:
            "This is not a Vetro pairing code. Open Pair Device in Vetro for Mac, then scan its code."
        case let .invalidManualInput(reason):
            reason
        case .expiredPayload:
            "This code is too old. Scan the new code on your Mac."
        case .persistenceFailed:
            "This device could not save the pairing. Unlock it, then try again."
        case let .transportFailed(reason):
            reason
        case .tailnetPeerDenied:
            "This Mac does not allow this device on its tailnet."
        case .tierLimitReached:
            "Free includes 1 Mac on the local network or Tailscale. Upgrade to Vetro Personal for unlimited Macs."
        case .routeNeedsPersonal(.extraHost):
            """
            Free includes Tailscale for 1 Mac. Remote access to this Mac requires Vetro Personal. \
            Your local network pairings stay active.
            """
        case .routeNeedsPersonal(.cloudflareTunnel):
            "Your own Cloudflare Tunnel requires Vetro Personal. Your local network pairings stay active."
        case let .cloudflareAccessRequired(hostname, .signInRequired):
            "Cloudflare Access sign-in is required for \(hostname)."
        case let .cloudflareAccessRequired(hostname, .policyDenied):
            "Cloudflare Access policy denied access to \(hostname)."
        case .hostAppOutdated:
            "Update Vetro on this Mac"
        case .clientAppOutdated:
            "Update Vetro on this device"
        }
    }
}

extension ClientPairingError {
    static func sentence(for error: NetworkAdapterError) -> LocalizedStringResource {
        switch error {
        case .pairingNotActive, .pairingTokenExpired, .pairingTokenReplayed, .quickTunnelDisabled, .quickTunnelExpired:
            ClientPairingError.expiredPayload.userMessage
        case .manualVerificationDenied, .quickTunnelApprovalDenied, .unauthorizedPeer:
            "The Mac did not accept the pairing. Scan the new code on your Mac."
        case .hostBusy:
            "Another device controls this Mac. End that Session, then scan again."
        case .peerPersistenceFailed:
            "The Mac could not save the pairing. Open Vetro for Mac, then scan again."
        case let .unverifiedHandshakeRejection(code):
            sentence(forCode: code)
        case .identityGenerationFailed, .listenerFailed, .connectionFailed, .connectionClosed, .requestTimedOut,
             .invalidHandshakeHeader, .messageTooLarge, .tailscaleLocalAPIUnavailable, .tailscalePeerDenied,
             .cloudflareAccessUnauthorized, .cloudflareAccessForbidden, .cloudflareJWKSUnavailable,
             .dualWebSocketMediaBindFailed, .cloudflaredUnavailable, .hostDoesNotSupportQuickPower,
             .powerActionReplyUncertain, .powerActionCancelledByCaller, .noise, .protocolViolation:
            """
            This device did not reach the Mac. Use the same Wi-Fi network, \
            and allow Local Network for Vetro in Settings.
            """
        }
    }

    private static func sentence(forCode code: HandshakeRejectionCode) -> LocalizedStringResource {
        switch code {
        case .pairingExpired, .pairingReplayed, .quickTunnelUnavailable:
            sentence(for: .pairingTokenExpired)
        case .hostBusy:
            sentence(for: NetworkAdapterError.hostBusy)
        case .peerPersistenceFailed:
            sentence(for: .peerPersistenceFailed(""))
        case .unauthorizedPeer, .manualVerificationDenied, .quickTunnelApprovalDenied, .authenticationFailed:
            sentence(for: NetworkAdapterError.manualVerificationDenied)
        case .tailscalePeerDenied, .tailscaleLocalAPIUnavailable, .cloudflareAccessDenied,
             .dualWebSocketMediaBindFailed:
            sentence(for: .connectionClosed)
        }
    }
}
