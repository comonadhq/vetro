import CoreProtocol
import Foundation

public enum InputEngineError: Error, Equatable, Sendable {
    case sessionInactive
    case accessibilityPermissionMissing
    case screenLocked
    case secureEventInputActive
    case protocolViolation(ProtocolError)
    case eventCreationFailed(String)
    case surfaceUnavailable
    case staleSurfaceToken
    case surfaceGeometryChanged
    case pointerOutsideSurface
    case surfaceOccluded
    case focusedApplicationNotFrontmost
    case surfaceRevisionExhausted
}

public enum InputReleaseReason: Equatable, Sendable {
    case disconnect
    case revocation
    case permissionRevoked
    case viewOnlyEnabled
    case stopHosting
    case surfaceChanged
    case biometricUnlock
    case screenLocked
    case secureEventInputActive
    case gatedAction
    case clientSilent
    case phoneSilent
}
