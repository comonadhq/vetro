import ApplicationServices
import CoreGraphics

public struct SystemPointPort: PointElementPort, ScrollPlacePort {
    private static let elementTimeoutSeconds: Float = 0.05
    private static let attributes = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        kAXParentAttribute,
        kAXCloseButtonAttribute
    ]

    private let system: SystemAccessibilityPort
    private let isLeftOut: @Sendable (Int32) -> Bool

    public init(
        system: SystemAccessibilityPort = SystemAccessibilityPort(),
        leavingOut isLeftOut: @escaping @Sendable (Int32) -> Bool = { _ in false }
    ) {
        self.system = system
        self.isLeftOut = isLeftOut
    }

    public var now: ContinuousClock.Instant {
        system.now
    }

    public func rest() async {
        try? await Task.sleep(for: .milliseconds(20))
    }

    public func element(at point: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement? {
        try element(at: point, owner: nil)
    }

    public func role(of element: AccessibilityElement) throws(AccessibilityFailure) -> PointRole {
        try refuseOwnElement(element)
        let values = try system.copyValues([kAXRoleAttribute, kAXParentAttribute], of: element)
        return PointRole(role: values[0] as? String ?? "", parent: SystemAccessibilityPort.element(values[1]))
    }

    public func element(at point: CGPoint, owner: Int32?) throws(AccessibilityFailure) -> AccessibilityElement? {
        let place = owner.map { PointOwner.ofWindow(ownerPID: $0, ownPID: getpid()) }
            ?? .current(at: point, leavingOut: isLeftOut)
        let root: AXUIElement
        switch place {
        case .ownApp:
            return nil
        case .anyApp:
            root = AXUIElementCreateSystemWide()
        case let .app(processID):
            root = AXUIElementCreateApplication(processID)
            AXUIElementSetMessagingTimeout(root, Self.elementTimeoutSeconds)
        }
        var found: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(
            root,
            Float(point.x),
            Float(point.y),
            &found
        )
        guard error != .noValue else {
            return nil
        }
        try SystemAccessibilityPort.check(error)
        return found.map(AccessibilityElement.init)
    }

    public func foundPoint(
        _ element: AccessibilityElement,
        at point: CGPoint
    ) throws(AccessibilityFailure) -> FoundPoint {
        let processID = try refuseOwnElement(element)
        let values = try system.copyValues(Self.attributes, of: element)
        let role = values[0] as? String ?? ""
        let closeButton = SystemAccessibilityPort.element(values[5])
        return FoundPoint(
            part: PointPart(
                role: role,
                subrole: values[1] as? String,
                frame: Self.frame(position: values[2], size: values[3]),
                closeButtonFrame: closeButton.flatMap(frame)
            ),
            processID: processID,
            parent: SystemAccessibilityPort.element(values[4]),
            isSelected: PointKindRules.isField(role) && isSelected(element, at: point)
        )
    }

    @discardableResult
    private func refuseOwnElement(_ element: AccessibilityElement) throws(AccessibilityFailure) -> pid_t {
        var processID: pid_t = 0
        AXUIElementGetPid(element.reference, &processID)
        guard processID != getpid() else {
            throw .gone
        }
        AXUIElementSetMessagingTimeout(element.reference, Self.elementTimeoutSeconds)
        return processID
    }

    private func isSelected(_ element: AccessibilityElement, at point: CGPoint) -> Bool {
        var place = point
        var hit: CFTypeRef?
        guard let position = AXValueCreate(.cgPoint, &place),
              AXUIElementCopyParameterizedAttributeValue(
                  element.reference,
                  kAXRangeForPositionParameterizedAttribute as CFString,
                  position,
                  &hit
              ) == .success,
              let character = hit.flatMap(Self.range),
              let selection = (try? system.attribute(kAXSelectedTextRangeAttribute, of: element.reference))
                  .flatMap(Self.range)
        else {
            return false
        }
        return PointKindRules.isSelected(character.location, from: selection.location, count: selection.length)
    }

    private func frame(of element: AccessibilityElement) -> CGRect? {
        AXUIElementSetMessagingTimeout(element.reference, Self.elementTimeoutSeconds)
        return (try? system.copyValues([kAXPositionAttribute, kAXSizeAttribute], of: element))
            .flatMap { Self.frame(position: $0[0], size: $0[1]) }
    }

    private static func range(_ value: AnyObject) -> CFRange? {
        var range = CFRange()
        guard CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &range)
        else {
            return nil
        }
        return range
    }

    private static func frame(position: AnyObject, size: AnyObject) -> CGRect? {
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent)
        else {
            return nil
        }
        return CGRect(origin: origin, size: extent)
    }
}
