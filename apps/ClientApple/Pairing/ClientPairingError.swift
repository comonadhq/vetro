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
    case cameraFailed
    case invalidQRCode(String)
    case invalidManualInput(LocalizedStringResource)
    case expiredPayload
    case persistenceFailed(String)
    case transportFailed(LocalizedStringResource)
    case unreached
    case localNetworkOff
    case refused(PairingRefusal)
    case tailnetPeerDenied
    case needsPlan
    case cloudflareAccessRequired(hostname: String, reason: CloudflareAccessFailureReason)
    case hostAppOutdated
    case clientAppOutdated

    static let busyWithAnotherConnection = Self.transportFailed(
        "Vetro is busy with another connection. Wait until it ends, then try again."
    )

    var userMessage: LocalizedStringResource {
        switch self {
        case .cameraFailed:
            "The camera did not start. Close other apps that use it, then try again."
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
            "This device did not reach the Mac. Join the Wi-Fi network of the Mac, then try again."
        case .localNetworkOff:
            "Vetro may not use your network. Turn on Local Network for Vetro, then scan the code again."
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
        case .needsPlan:
            PersonalUpgradeCopy.headline
        case let .cloudflareAccessRequired(hostname, .signInRequired):
            "Cloudflare needs a sign-in for \(hostname). Sign in, then try again."
        case let .cloudflareAccessRequired(hostname, .policyDenied):
            "Cloudflare does not let you in at \(hostname). Ask the owner of the address for access."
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
            "This key is too old. Copy the new One-Time Key from your Mac."
        case .refused(.notAccepted) where isTyped:
            "The Mac did not accept these details. Copy the new details from your Mac."
        default:
            userMessage
        }
    }

    var linkSentence: LocalizedStringResource {
        switch self {
        case .expiredPayload:
            "This link is too old. Copy the new pairing link on your Mac."
        case .invalidQRCode:
            "This is not a pairing link. Click Copy Pairing Link on your Mac."
        case .refused(.notAccepted):
            "The Mac did not accept this link. Copy the new pairing link on your Mac."
        default:
            userMessage
        }
    }

    func named(for request: PairingRequest, with access: LocalNetworkAccess) -> Self {
        self == .unreached && access == .refused && request.hasLocalAddress ? .localNetworkOff : self
    }

    static func failure(for error: NetworkAdapterError) -> Self {
        switch error {
        case .pairingNotActive, .pairingTokenExpired, .pairingTokenReplayed, .quickTunnelDisabled, .quickTunnelExpired:
            .expiredPayload
        case .protocolViolation(.unsupportedProtocolVersion):
            .transportFailed(RouteUnreachableReason.differentAppVersion.localizedDetail)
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

private extension PairingRequest {
    var hasLocalAddress: Bool {
        switch self {
        case let .qr(payload): payload.endpoints.contains { $0.hasPrefix("lan://") }
        case let .manual(parsed): parsed.route.isLocalNetwork
        }
    }
}

extension PendingTailnetPairing {
    var reason: ClientPairingError {
        deniedNodeLoginName == nil ? .unreached : .tailnetPeerDenied
    }
}

struct PairingRouteResults {
    private var answer = ClientPairingError.unreached
    private var isDeniedByTailnetHost = false
    private var cloudflare: (hostname: String, reason: CloudflareAccessFailureReason)?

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
        return .unreached
    }

    var failureAfterCode: ClientPairingError {
        failure == .unreached ? .refused(.notAccepted) : failure
    }
}
