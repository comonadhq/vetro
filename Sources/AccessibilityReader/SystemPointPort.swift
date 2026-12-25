import ApplicationServices
import CoreGraphics

public struct SystemPointPort: ScrollPlacePort {
    private static let elementTimeoutSeconds: Float = 0.05

    private let system = SystemAccessibilityPort()

    public init() {}

    public func element(at point: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement? {
        let root: AXUIElement
        switch PointOwner.current(at: point) {
        case .ownApp:
            return nil
        case .anyApp:
            root = AXUIElementCreateSystemWide()
        case let .app(processID):
            root = AXUIElementCreateApplication(processID)
            AXUIElementSetMessagingTimeout(root, Self.elementTimeoutSeconds)
        }
        var found: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &found)
        guard error != .noValue else {
            return nil
        }
        try SystemAccessibilityPort.check(error)
        return found.map(AccessibilityElement.init)
    }

    public func role(of element: AccessibilityElement) throws(AccessibilityFailure) -> PointRole {
        var processID: pid_t = 0
        AXUIElementGetPid(element.reference, &processID)
        guard processID != getpid() else {
            throw .gone
        }
        AXUIElementSetMessagingTimeout(element.reference, Self.elementTimeoutSeconds)
        let values = try system.copyValues([kAXRoleAttribute, kAXParentAttribute], of: element)
        return PointRole(role: values[0] as? String ?? "", parent: SystemAccessibilityPort.element(values[1]))
    }
}
