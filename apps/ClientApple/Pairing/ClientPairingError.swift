import Foundation
import NetworkAdapters
import TransportCore

enum CloudflareAccessFailureReason: Equatable, Sendable {
    case signInRequired
    case policyDenied
}

enum PairingRefusal: Equatable, Sendable {
    case notAccepted
    case busy
    case notSaved
}

enum ClientPairingError: Error, Equatable, Sendable {
    case cameraPermissionDenied
    case invalidQRCode(String)
    case invalidManualInput(LocalizedStringResource)
    case expiredPayload
    case persistenceFailed(String)
    case transportFailed(LocalizedStringResource)
    case unreached
    case refused(PairingRefusal)
    case tailnetPeerDenied
    case tierLimitReached
    case routeNeedsPersonal(RouteDenial)
    case cloudflareAccessRequired(hostname: String, reason: CloudflareAccessFailureReason)
    case hostAppOutdated
    case clientAppOutdated

    static let busyWithAnotherConnection = Self.transportFailed(
        "Vetro is busy with another connection. Wait until it ends, then try again."
    )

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
        case .unreached:
            """
            This device did not reach the Mac. Use the same Wi-Fi network, \
            and allow Local Network for Vetro in Settings.
            """
        case .refused(.notAccepted):
            "The Mac did not accept the pairing. Scan the new code on your Mac."
        case .refused(.busy):
            "Another device controls this Mac. End that Session, then pair again."
        case .refused(.notSaved):
            "The Mac could not save the pairing. Open Vetro for Mac, then pair again."
        case .tailnetPeerDenied:
            """
            This Mac allows only its own Tailscale account. \
            Sign in to Tailscale with the account of the Mac, then pair again.
            """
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
    func sentence(forTypedDetails isTyped: Bool) -> LocalizedStringResource {
        switch self {
        case .expiredPayload where isTyped:
            "This key is too old. Copy the new Pre-Shared Key from your Mac."
        case .refused(.notAccepted) where isTyped:
            "The Mac did not accept these details. Copy the new details from your Mac."
        default:
            userMessage
        }
    }

    static func failure(for error: NetworkAdapterError) -> Self {
        switch error {
        case .pairingNotActive, .pairingTokenExpired, .pairingTokenReplayed, .quickTunnelDisabled, .quickTunnelExpired:
            .expiredPayload
        case .manualVerificationDenied, .quickTunnelApprovalDenied, .unauthorizedPeer, .noise, .protocolViolation,
             .invalidHandshakeHeader:
            .refused(.notAccepted)
        case .hostBusy:
            .refused(.busy)
        case .peerPersistenceFailed:
            .refused(.notSaved)
        case let .unverifiedHandshakeRejection(code):
            failure(forCode: code)
        case .identityGenerationFailed, .listenerFailed, .connectionFailed, .connectionClosed, .requestTimedOut,
             .messageTooLarge, .tailscaleLocalAPIUnavailable, .tailscalePeerDenied, .cloudflareAccessUnauthorized,
             .cloudflareAccessForbidden, .cloudflareJWKSUnavailable, .dualWebSocketMediaBindFailed,
             .cloudflaredUnavailable, .hostDoesNotSupportQuickPower, .powerActionReplyUncertain,
             .powerActionCancelledByCaller:
            .unreached
        }
    }

    private static func failure(forCode code: HandshakeRejectionCode) -> Self {
        switch code {
        case .pairingExpired, .pairingReplayed, .quickTunnelUnavailable:
            .expiredPayload
        case .hostBusy:
            .refused(.busy)
        case .peerPersistenceFailed:
            .refused(.notSaved)
        case .unauthorizedPeer, .manualVerificationDenied, .quickTunnelApprovalDenied, .authenticationFailed:
            .refused(.notAccepted)
        case .tailscalePeerDenied, .tailscaleLocalAPIUnavailable, .cloudflareAccessDenied,
             .dualWebSocketMediaBindFailed:
            .unreached
        }
    }
}

extension PendingTailnetPairing {
    var reason: ClientPairingError {
        deniedNodeLoginName == nil ? .unreached : .tailnetPeerDenied
    }
}

struct PairingRouteResults {
    var routeDenial: RouteDenial?
    var hasUnresolvedTailnetRoute = false
    private var answer = ClientPairingError.unreached
    private var isDeniedByTailnetHost = false
    private var cloudflare: (hostname: String, reason: CloudflareAccessFailureReason)?

    init(routeDenial: RouteDenial?) {
        self.routeDenial = routeDenial
    }

    mutating func note(
        _ error: NetworkAdapterError?,
        cloudflare: (hostname: String, reason: CloudflareAccessFailureReason)?
    ) {
        self.cloudflare = cloudflare ?? self.cloudflare
        guard let error else {
            return
        }
        if case .tailscalePeerDenied = error {
            isDeniedByTailnetHost = true
        }
        if answer == .unreached {
            answer = .failure(for: error)
        }
    }

    var failure: ClientPairingError {
        if answer != .unreached {
            return answer
        }
        if let cloudflare {
            return .cloudflareAccessRequired(hostname: cloudflare.hostname, reason: cloudflare.reason)
        }
        if isDeniedByTailnetHost {
            return .tailnetPeerDenied
        }
        if let routeDenial, !hasUnresolvedTailnetRoute {
            return .routeNeedsPersonal(routeDenial)
        }
        return .unreached
    }
}
