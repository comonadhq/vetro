import CoreProtocol
import Foundation

public enum InputSurfaceGeometry: Equatable, Sendable {
    case display(surface: SurfaceToken, id: UInt32, bounds: DisplayBounds)
    case window(WindowInputGeometry)

    public var surface: SurfaceToken {
        switch self {
        case let .display(surface, _, _):
            surface
        case let .window(geometry):
            geometry.surface
        }
    }
}

public enum SurfaceChangeReason: Equatable, Sendable {
    case selection
    case geometryChanged
    case windowInactive
    case disconnect
    case hostQuit
    case privacyLock
    case captureFailed
}

public enum InputSurfaceState: Equatable, Sendable {
    case unavailable
    case changing(SurfaceToken)
    case ready(InputSurfaceGeometry)
}

public enum WindowInputValidation: Equatable, Sendable {
    case valid
    case geometryChanged
    case occluded
    case notFrontmost
    case unavailable
}

public enum WindowValidationTarget: Equatable, Sendable {
    case pointer(GlobalPointerPoint)
    case currentPointer
    case frontmostApplication
}

public protocol LiveWindowGeometryChecking: Sendable {
    func validateWindow(_ geometry: WindowInputGeometry, target: WindowValidationTarget) -> WindowInputValidation
}

public struct AlwaysValidWindowGeometryChecker: LiveWindowGeometryChecking {
    public init() {}

    public func validateWindow(_: WindowInputGeometry, target _: WindowValidationTarget) -> WindowInputValidation {
        .valid
    }
}
