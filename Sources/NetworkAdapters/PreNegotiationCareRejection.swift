import CoreProtocol
import CryptoNoise
import Foundation

public struct PreNegotiationCareRejection: Equatable, Sendable {
    public let sessionID: UUID
    public let peerPublicKey: NoisePublicKey
    public let message: ControlMessage

    public init(sessionID: UUID, peerPublicKey: NoisePublicKey, message: ControlMessage) {
        self.sessionID = sessionID
        self.peerPublicKey = peerPublicKey
        self.message = message
    }

    static func isClientCareControlMessage(_ message: ControlMessage) -> Bool {
        switch message {
        case .listCareApps, .requestCarePreview, .confirmCarePreview, .cancelCarePreview,
             .cleanup(.scan), .cleanup(.clean), .openApps(.quit):
            true
        default:
            false
        }
    }
}
