import Foundation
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
            "Camera access is required to scan a Mac pairing QR code."
        case let .invalidQRCode(reason):
            "Invalid pairing QR code: \(reason)"
        case let .invalidManualInput(reason):
            reason
        case .expiredPayload:
            "This pairing code has expired. Generate a fresh offer on your Mac."
        case let .persistenceFailed(reason):
            "Could not save pairing credentials in Keychain: \(reason)"
        case let .transportFailed(reason):
            "Could not complete pairing handshake: \(reason)"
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
