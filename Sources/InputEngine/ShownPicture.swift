import CoreProtocol

public struct ShownPicture: Sendable {
    private let geometry: InputSurfaceGeometry
    private let checker: (any LiveWindowGeometryChecking)?

    init(geometry: InputSurfaceGeometry, checker: (any LiveWindowGeometryChecking)?) {
        self.geometry = geometry
        self.checker = checker
    }

    public var revision: UInt64 {
        geometry.surface.revision
    }

    public func frame(x: Double, y: Double, width: Double, height: Double) -> PictureFrame? {
        shows(x: x + width / 2, y: y + height / 2)
            ? geometry.pictureFrame(x: x, y: y, width: width, height: height) : nil
    }

    public func shows(x: Double, y: Double) -> Bool {
        guard case let .window(window) = geometry, let checker else {
            return true
        }
        return checker.validateWindow(window, target: .pointer(GlobalPointerPoint(x: x, y: y))) == .valid
    }
}

public extension InputEngine {
    var shownPicture: ShownPicture? {
        guard case let .ready(geometry) = currentSurfaceState else {
            return nil
        }
        return ShownPicture(geometry: geometry, checker: liveWindowChecker)
    }
}
