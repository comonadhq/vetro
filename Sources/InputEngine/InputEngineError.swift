import CoreProtocol
import Foundation

public enum InputEngineError: Error, Equatable, Sendable {
    case sessionInactive
    case accessibilityPermissionMissing
    case protocolViolation(ProtocolError)
    case eventCreationFailed(String)
}

public enum InputReleaseReason: Equatable, Sendable {
    case disconnect
    case revocation
    case permissionRevoked
    case viewOnlyEnabled
    case stopHosting
}
