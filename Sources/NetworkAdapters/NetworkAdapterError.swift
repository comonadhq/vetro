import CoreProtocol
import CryptoNoise
import Foundation
import TransportCore

public enum HandshakeRejectionCode: UInt8, Equatable, Sendable {
    case unauthorizedPeer = 0x81
    case pairingExpired = 0x82
    case pairingReplayed = 0x83
    case hostBusy = 0x84
    case peerPersistenceFailed = 0x85
    case authenticationFailed = 0x86
    case manualVerificationDenied = 0x87
    case tailscalePeerDenied = 0x88
    case tailscaleLocalAPIUnavailable = 0x89
    case cloudflareAccessDenied = 0x8A
    case quickTunnelUnavailable = 0x8B
    case quickTunnelApprovalDenied = 0x8C
    case dualWebSocketMediaBindFailed = 0x8D
}

public enum NetworkAdapterError: Error, Equatable, Sendable {
    case identityGenerationFailed(String)
    case listenerFailed(String)
    case connectionFailed(String)
    case connectionClosed
    case requestTimedOut
    case invalidHandshakeHeader
    case messageTooLarge(maxBytes: Int, actual: Int)
    case pairingNotActive
    case pairingTokenExpired
    case pairingTokenReplayed
    case manualVerificationDenied
    case unauthorizedPeer
    case hostBusy
    case unverifiedHandshakeRejection(HandshakeRejectionCode)
    case peerPersistenceFailed(String)
    case tailscaleLocalAPIUnavailable(String)
    case tailscalePeerDenied(String)
    case cloudflareAccessUnauthorized(String)
    case cloudflareAccessForbidden(String)
    case cloudflareJWKSUnavailable(String)
    case quickTunnelDisabled
    case quickTunnelExpired
    case quickTunnelApprovalDenied
    case dualWebSocketMediaBindFailed(String)
    case cloudflaredUnavailable(String)
    case hostDoesNotSupportQuickPower
    case powerActionReplyUncertain(String)
    case powerActionCancelledByCaller
    case noise(NoiseError)
    case protocolViolation(ProtocolError)

    public var rejectionCode: HandshakeRejectionCode {
        switch self {
        case .unauthorizedPeer:
            .unauthorizedPeer
        case .pairingTokenExpired, .pairingNotActive:
            .pairingExpired
        case .pairingTokenReplayed:
            .pairingReplayed
        case .hostBusy:
            .hostBusy
        case let .unverifiedHandshakeRejection(code):
            code
        case .peerPersistenceFailed:
            .peerPersistenceFailed
        case .manualVerificationDenied:
            .manualVerificationDenied
        case .tailscalePeerDenied:
            .tailscalePeerDenied
        case .tailscaleLocalAPIUnavailable:
            .tailscaleLocalAPIUnavailable
        case .cloudflareAccessUnauthorized, .cloudflareAccessForbidden, .cloudflareJWKSUnavailable:
            .cloudflareAccessDenied
        case .quickTunnelDisabled, .quickTunnelExpired:
            .quickTunnelUnavailable
        case .quickTunnelApprovalDenied:
            .quickTunnelApprovalDenied
        case .dualWebSocketMediaBindFailed:
            .dualWebSocketMediaBindFailed
        case .identityGenerationFailed,
             .listenerFailed,
             .connectionFailed,
             .connectionClosed,
             .requestTimedOut,
             .invalidHandshakeHeader,
             .messageTooLarge,
             .cloudflaredUnavailable,
             .hostDoesNotSupportQuickPower,
             .powerActionReplyUncertain,
             .powerActionCancelledByCaller,
             .noise,
             .protocolViolation:
            .authenticationFailed
        }
    }

    public var isDecisionOfTheHost: Bool {
        switch self {
        case .unauthorizedPeer,
             .hostBusy,
             .pairingNotActive,
             .manualVerificationDenied,
             .quickTunnelApprovalDenied,
             .peerPersistenceFailed,
             .tailscalePeerDenied:
            true
        case .identityGenerationFailed,
             .listenerFailed,
             .connectionFailed,
             .connectionClosed,
             .requestTimedOut,
             .invalidHandshakeHeader,
             .messageTooLarge,
             .pairingTokenExpired,
             .pairingTokenReplayed,
             .unverifiedHandshakeRejection,
             .tailscaleLocalAPIUnavailable,
             .cloudflareAccessUnauthorized,
             .cloudflareAccessForbidden,
             .cloudflareJWKSUnavailable,
             .quickTunnelDisabled,
             .quickTunnelExpired,
             .dualWebSocketMediaBindFailed,
             .cloudflaredUnavailable,
             .hostDoesNotSupportQuickPower,
             .powerActionReplyUncertain,
             .powerActionCancelledByCaller,
             .noise,
             .protocolViolation:
            false
        }
    }

    public var isAddressReachabilityFailure: Bool {
        switch self {
        case .connectionFailed,
             .connectionClosed,
             .requestTimedOut:
            true
        case .identityGenerationFailed,
             .listenerFailed,
             .invalidHandshakeHeader,
             .messageTooLarge,
             .pairingNotActive,
             .pairingTokenExpired,
             .pairingTokenReplayed,
             .manualVerificationDenied,
             .unauthorizedPeer,
             .hostBusy,
             .unverifiedHandshakeRejection,
             .peerPersistenceFailed,
             .tailscaleLocalAPIUnavailable,
             .tailscalePeerDenied,
             .cloudflareAccessUnauthorized,
             .cloudflareAccessForbidden,
             .cloudflareJWKSUnavailable,
             .quickTunnelDisabled,
             .quickTunnelExpired,
             .quickTunnelApprovalDenied,
             .dualWebSocketMediaBindFailed,
             .cloudflaredUnavailable,
             .hostDoesNotSupportQuickPower,
             .powerActionReplyUncertain,
             .powerActionCancelledByCaller,
             .noise,
             .protocolViolation:
            false
        }
    }

    public static func fromUnverifiedRejectionCode(_ rejectionCode: HandshakeRejectionCode) -> Self {
        switch rejectionCode {
        case .unauthorizedPeer, .hostBusy, .peerPersistenceFailed, .manualVerificationDenied,
             .quickTunnelApprovalDenied:
            .unverifiedHandshakeRejection(rejectionCode)
        case .pairingExpired, .pairingReplayed, .authenticationFailed, .tailscalePeerDenied,
             .tailscaleLocalAPIUnavailable, .cloudflareAccessDenied, .quickTunnelUnavailable,
             .dualWebSocketMediaBindFailed:
            from(rejectionCode: rejectionCode)
        }
    }

    public func heard(over route: TransportRoute) -> Self {
        guard case .localNetwork = route else {
            return self
        }
        return switch self {
        case .tailscalePeerDenied, .tailscaleLocalAPIUnavailable: .unverifiedHandshakeRejection(rejectionCode)
        default: self
        }
    }

    static func fromUnverifiedQuicRejectionCode(_ rejectionCode: HandshakeRejectionCode) -> Self {
        fromTunnelRejectionCode(rejectionCode) == nil
            ? fromUnverifiedRejectionCode(rejectionCode)
            : .unverifiedHandshakeRejection(rejectionCode)
    }

    public static func from(rejectionCode: HandshakeRejectionCode) -> Self {
        if let tunnelError = fromTunnelRejectionCode(rejectionCode) {
            return tunnelError
        }
        switch rejectionCode {
        case .unauthorizedPeer:
            return .unauthorizedPeer
        case .pairingExpired:
            return .pairingTokenExpired
        case .pairingReplayed:
            return .pairingTokenReplayed
        case .hostBusy:
            return .hostBusy
        case .peerPersistenceFailed:
            return .peerPersistenceFailed("remote host failed to persist pairing")
        case .manualVerificationDenied:
            return .manualVerificationDenied
        case .tailscalePeerDenied:
            return .tailscalePeerDenied("remote Tailscale peer denied by host policy")
        case .tailscaleLocalAPIUnavailable:
            return .tailscaleLocalAPIUnavailable("Host Tailscale LocalAPI is unavailable")
        default:
            return .noise(.authenticationFailed)
        }
    }

    private static func fromTunnelRejectionCode(_ rejectionCode: HandshakeRejectionCode) -> Self? {
        switch rejectionCode {
        case .cloudflareAccessDenied:
            .cloudflareAccessForbidden("Cloudflare Access denied the connection")
        case .quickTunnelUnavailable:
            .quickTunnelExpired
        case .quickTunnelApprovalDenied:
            .quickTunnelApprovalDenied
        case .dualWebSocketMediaBindFailed:
            .dualWebSocketMediaBindFailed("media lane binding rejected by Host")
        default:
            nil
        }
    }
}
