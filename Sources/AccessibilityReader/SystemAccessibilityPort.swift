import ApplicationServices
import Foundation

public struct SystemAccessibilityPort: AccessibilityPort {
    static let answerTimeoutSeconds: Float = 0.25
    private static let menuAttributes = [
        kAXTitleAttribute,
        kAXChildrenAttribute,
        kAXEnabledAttribute,
        kAXIdentifierAttribute,
        kAXMenuItemCmdCharAttribute,
        kAXMenuItemCmdGlyphAttribute,
        kAXMenuItemCmdModifiersAttribute
    ]

    public let leavesOut: @Sendable (Int32) -> Bool

    public init(leavingOut leavesOut: @escaping @Sendable (Int32) -> Bool = { _ in false }) {
        self.leavesOut = leavesOut
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), Self.answerTimeoutSeconds)
    }

    public var now: ContinuousClock.Instant {
        .now
    }

    public func menuBar(of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        let app = AXUIElementCreateApplication(processID)
        return try Self.element(attribute(kAXMenuBarAttribute, of: app))
    }

    public func menuNode(_ element: AccessibilityElement) throws(AccessibilityFailure) -> MenuNode {
        let values = try copyValues(Self.menuAttributes, of: element)
        return try MenuNode(
            element: element,
            title: values[0] as? String ?? "",
            isEnabled: values[2] as? Bool ?? true,
            action: Self.text(values[3]),
            shortcut: RawMenuShortcut(
                character: values[4] as? String,
                glyph: values[5] as? Int,
                modifiers: values[6] as? Int ?? 0
            ),
            children: (values[1] as? [AnyObject] ?? []).compactMap(Self.element)
        )
    }

    public func isFrontmost(_ processID: Int32) throws(AccessibilityFailure) -> Bool {
        try attribute(kAXFrontmostAttribute, of: AXUIElementCreateApplication(processID)) as? Bool ?? false
    }

    public func press(_ element: AccessibilityElement) throws(AccessibilityFailure) {
        try Self.check(AXUIElementPerformAction(element.reference, kAXPressAction as CFString))
    }

    func copyValues(
        _ names: [String],
        of element: AccessibilityElement
    ) throws(AccessibilityFailure) -> [AnyObject] {
        var copied: CFArray?
        try Self.check(AXUIElementCopyMultipleAttributeValues(
            element.reference,
            names as CFArray,
            AXCopyMultipleAttributeOptions(),
            &copied
        ))
        guard let values = copied as? [AnyObject], values.count == names.count else {
            throw .gone
        }
        return values
    }

    func attribute(_ name: String, of element: AXUIElement) throws(AccessibilityFailure) -> AnyObject? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        guard error != .noValue, error != .attributeUnsupported else {
            return nil
        }
        try Self.check(error)
        return value
    }

    private static func text(_ value: AnyObject) throws(AccessibilityFailure) -> String? {
        var error = AXError.success
        if CFGetTypeID(value) == AXValueGetTypeID(),
           AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .axError, &error),
           error != .noValue, error != .attributeUnsupported {
            try check(error)
        }
        return value as? String
    }

    static func check(_ error: AXError) throws(AccessibilityFailure) {
        switch error {
        case .success:
            return
        case .apiDisabled:
            throw .notAllowed
        case .cannotComplete:
            throw .noAnswer
        default:
            throw .gone
        }
    }

    static func element(_ value: AnyObject?) -> AccessibilityElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return AccessibilityElement(unsafeDowncast(value, to: AXUIElement.self))
    }
}
