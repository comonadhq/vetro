import CoreProtocol
import CryptoNoise
import Foundation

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
    case peerPersistenceFailed(String)
    case tailscaleLocalAPIUnavailable(String)
    case tailscalePeerDenied(String)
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
        case .peerPersistenceFailed:
            .peerPersistenceFailed
        case .manualVerificationDenied:
            .manualVerificationDenied
        case .tailscalePeerDenied:
            .tailscalePeerDenied
        case .tailscaleLocalAPIUnavailable:
            .tailscaleLocalAPIUnavailable
        case .identityGenerationFailed,
             .listenerFailed,
             .connectionFailed,
             .connectionClosed,
             .requestTimedOut,
             .invalidHandshakeHeader,
             .messageTooLarge,
             .noise,
             .protocolViolation:
            .authenticationFailed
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
             .peerPersistenceFailed,
             .tailscaleLocalAPIUnavailable,
             .tailscalePeerDenied,
             .noise,
             .protocolViolation:
            false
        }
    }

    public static func from(rejectionCode: HandshakeRejectionCode) -> Self {
        switch rejectionCode {
        case .unauthorizedPeer:
            .unauthorizedPeer
        case .pairingExpired:
            .pairingTokenExpired
        case .pairingReplayed:
            .pairingTokenReplayed
        case .hostBusy:
            .hostBusy
        case .peerPersistenceFailed:
            .peerPersistenceFailed("remote host failed to persist pairing")
        case .manualVerificationDenied:
            .manualVerificationDenied
        case .tailscalePeerDenied:
            .tailscalePeerDenied("remote Tailscale peer denied by host policy")
        case .tailscaleLocalAPIUnavailable:
            .tailscaleLocalAPIUnavailable("Host Tailscale LocalAPI is unavailable")
        case .authenticationFailed:
            .noise(.authenticationFailed)
        }
    }
}
