import ApplicationServices
import CoreGraphics
import Foundation

public extension SystemAccessibilityPort {
    private static let screenAttributes = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXTitleAttribute,
        kAXDescriptionAttribute,
        kAXPlaceholderValueAttribute,
        kAXEnabledAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        kAXChildrenAttribute
    ]

    func screenPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> ScreenPart {
        let values = try copyValues(Self.screenAttributes, of: element)
        let role = values[0] as? String ?? ""
        return try ScreenPart(
            element: element,
            role: role,
            subrole: values[1] as? String,
            title: values[2] as? String ?? "",
            help: values[3] as? String ?? "",
            placeholder: values[4] as? String ?? "",
            number: WindowRules.hasNumber(role) ? number(of: element) : nil,
            isEnabled: values[5] as? Bool ?? true,
            frame: Self.frame(position: values[6], size: values[7]),
            children: (values[8] as? [AnyObject] ?? []).compactMap(Self.element)
        )
    }

    func element(at point: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement? {
        var found: AXUIElement?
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
        return found.map(AccessibilityElement.init)
    }

    func append(_ text: String, to element: AccessibilityElement) throws(AccessibilityFailure) {
        let field = element.reference
        try Self.check(AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue))
        guard let count = try attribute(kAXNumberOfCharactersAttribute, of: field) as? Int,
              let end = Self.value(of: CFRange(location: count, length: 0))
        else {
            throw .gone
        }
        try Self.check(AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, end))
        guard let place = try attribute(kAXSelectedTextRangeAttribute, of: field), CFEqual(place, end) else {
            throw .gone
        }
        try Self.check(AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString))
    }

    private static func value(of range: CFRange) -> AXValue? {
        var range = range
        return AXValueCreate(.cfRange, &range)
    }

    private static func frame(position: AnyObject, size: AnyObject) -> CGRect? {
        guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else {
            return nil
        }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &origin),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent)
        else {
            return nil
        }
        return CGRect(origin: origin, size: extent)
    }
}
