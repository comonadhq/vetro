import ApplicationServices
import CoreProtocol

public enum PlaceInApp: Equatable, Sendable {
    case screen(SurfaceRect)
    case otherPart
    case outside
}

public protocol ScreenElementPort: Sendable {
    func element(at point: GlobalPointerPoint, of processID: Int32) throws(AccessibilityFailure)
        -> AccessibilityElement?
    func parent(of element: AccessibilityElement) throws(AccessibilityFailure) -> AccessibilityElement?
    func subrole(of element: AccessibilityElement) throws(AccessibilityFailure) -> String?
    func frame(of element: AccessibilityElement) throws(AccessibilityFailure) -> SurfaceRect?
}

public struct SimulatedScreen: Sendable {
    static let subrole = "iOSContentGroup"
    static let maxLevels = 24

    private let port: any ScreenElementPort

    public init(port: any ScreenElementPort = SystemAccessibilityPort()) {
        self.port = port
    }

    public func place(
        of point: GlobalPointerPoint,
        in processID: Int32
    ) throws(AccessibilityFailure) -> PlaceInApp {
        guard var element = try port.element(at: point, of: processID) else {
            return .outside
        }
        for _ in 0 ..< Self.maxLevels {
            if try port.subrole(of: element) == Self.subrole {
                return try port.frame(of: element).map(PlaceInApp.screen) ?? .otherPart
            }
            guard let parent = try port.parent(of: element) else {
                return .otherPart
            }
            element = parent
        }
        return .otherPart
    }
}

extension SystemAccessibilityPort: ScreenElementPort {
    public func element(
        at point: GlobalPointerPoint,
        of processID: Int32
    ) throws(AccessibilityFailure) -> AccessibilityElement? {
        var found: AXUIElement?
        var owner: pid_t = 0
        let error = AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(),
            Float(point.x),
            Float(point.y),
            &found
        )
        guard error != .noValue else {
            return nil
        }
        try Self.check(error)
        guard let found, AXUIElementGetPid(found, &owner) == .success, owner == processID else {
            return nil
        }
        return Self.element(found)
    }

    public func parent(of element: AccessibilityElement) throws(AccessibilityFailure) -> AccessibilityElement? {
        try Self.element(attribute(kAXParentAttribute, of: element.reference))
    }

    public func subrole(of element: AccessibilityElement) throws(AccessibilityFailure) -> String? {
        try attribute(kAXSubroleAttribute, of: element.reference) as? String
    }

    public func frame(of element: AccessibilityElement) throws(AccessibilityFailure) -> SurfaceRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let place = try Self.value(attribute(kAXPositionAttribute, of: element.reference)),
              let extent = try Self.value(attribute(kAXSizeAttribute, of: element.reference)),
              AXValueGetValue(place, .cgPoint, &origin),
              AXValueGetValue(extent, .cgSize, &size)
        else {
            return nil
        }
        return try? SurfaceRect(x: origin.x, y: origin.y, width: size.width, height: size.height)
    }

    private static func value(_ value: AnyObject?) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        return unsafeDowncast(value, to: AXValue.self)
    }
}
