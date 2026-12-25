import ApplicationServices
import Foundation

public extension SystemAccessibilityPort {
    private static let partAttributes = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXTitleAttribute,
        kAXMinValueAttribute,
        kAXMaxValueAttribute,
        kAXEnabledAttribute,
        kAXModalAttribute,
        kAXChildrenAttribute
    ]

    func isRunning(_ processID: Int32) -> Bool {
        kill(processID, 0) == 0 || errno == EPERM
    }

    func focusedWindow(of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        try Self.element(attribute(kAXFocusedWindowAttribute, of: AXUIElementCreateApplication(processID)))
    }

    func mainWindow(of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        try Self.element(attribute(kAXMainWindowAttribute, of: AXUIElementCreateApplication(processID)))
    }

    func parent(of element: AccessibilityElement) throws(AccessibilityFailure) -> AccessibilityElement? {
        try Self.element(attribute(kAXParentAttribute, of: element.reference))
    }

    func windows(of processID: Int32) throws(AccessibilityFailure) -> [AccessibilityElement] {
        let windows = try attribute(kAXWindowsAttribute, of: AXUIElementCreateApplication(processID)) as? [AnyObject]
        return (windows ?? []).compactMap(Self.element)
    }

    func windowPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> WindowPart {
        let values = try copyValues(Self.partAttributes, of: element)
        let role = values[0] as? String ?? ""
        return try WindowPart(
            element: element,
            role: role,
            subrole: values[1] as? String,
            title: values[2] as? String ?? "",
            number: WindowRules.hasNumber(role) ? number(of: element) : nil,
            minimum: values[3] as? Double,
            maximum: values[4] as? Double,
            isEnabled: values[5] as? Bool ?? true,
            isModal: values[6] as? Bool ?? false,
            children: (values[7] as? [AnyObject] ?? []).compactMap(Self.element)
        )
    }

    func text(of element: AccessibilityElement) throws(AccessibilityFailure) -> String? {
        try attribute(kAXValueAttribute, of: element.reference) as? String
    }

    internal func number(of element: AccessibilityElement) throws(AccessibilityFailure) -> Double? {
        try attribute(kAXValueAttribute, of: element.reference) as? Double
    }

    func bringToFront(_ window: AccessibilityElement, of processID: Int32) throws(AccessibilityFailure) {
        try Self.check(AXUIElementPerformAction(window.reference, kAXRaiseAction as CFString))
        try Self.check(AXUIElementSetAttributeValue(
            AXUIElementCreateApplication(processID),
            kAXFrontmostAttribute as CFString,
            kCFBooleanTrue
        ))
    }
}
