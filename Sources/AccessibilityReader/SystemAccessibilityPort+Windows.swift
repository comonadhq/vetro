import ApplicationServices
import Foundation

public extension SystemAccessibilityPort {
    private static let partAttributes = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXTitleAttribute,
        kAXValueAttribute,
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
        return WindowPart(
            element: element,
            role: values[0] as? String ?? "",
            subrole: values[1] as? String,
            title: values[2] as? String ?? "",
            text: values[3] as? String,
            number: values[3] as? Double,
            minimum: values[4] as? Double,
            maximum: values[5] as? Double,
            isEnabled: values[6] as? Bool ?? true,
            isModal: values[7] as? Bool ?? false,
            children: (values[8] as? [AnyObject] ?? []).compactMap(Self.element)
        )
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
