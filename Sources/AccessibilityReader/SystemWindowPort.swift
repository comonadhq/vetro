import ApplicationServices
import Foundation

public struct SystemWindowPort: WindowPort {
    private static let writeTimeoutSeconds: Float = 1
    private static let enhancedInterface = "AXEnhancedUserInterface"
    private static let stateAttributes = [
        kAXTitleAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        "AXFullScreen",
        kAXRoleAttribute
    ]

    private let isLeftOut: @Sendable (Int32) -> Bool

    public init(leavingOut isLeftOut: @escaping @Sendable (Int32) -> Bool = { _ in false }) {
        self.isLeftOut = isLeftOut
    }

    public var now: ContinuousClock.Instant {
        .now
    }

    public func pause(for duration: Duration) async {
        try? await Task.sleep(for: duration)
    }

    public func sightings() -> [WindowSighting] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        return sightings(in: CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? [])
    }

    func sightings(in entries: [[String: Any]]) -> [WindowSighting] {
        entries.compactMap { entry in
            guard entry[kCGWindowLayer as String] as? Int == 0,
                  let windowID = entry[kCGWindowNumber as String] as? UInt32,
                  let processID = entry[kCGWindowOwnerPID as String] as? Int32,
                  processID != ProcessInfo.processInfo.processIdentifier,
                  !isLeftOut(processID),
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else {
                return nil
            }
            let title = entry[kCGWindowName as String] as? String ?? ""
            return WindowSighting(windowID: windowID, processID: processID, title: title, frame: frame)
        }
    }

    public func windows(of processID: Int32) throws(WindowFailure) -> [WindowState] {
        let app = AXUIElementCreateApplication(processID)
        var value: CFTypeRef?
        try Self.check(AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value))
        var states: [WindowState] = []
        for element in (value as? [AnyObject] ?? []).compactMap(Self.element) {
            do {
                try states.append(state(of: element))
            } catch .gone {
                continue
            } catch .refused {
                continue
            } catch {
                throw error
            }
        }
        return states
    }

    public func window(at point: CGPoint, of processID: Int32) throws(WindowFailure) -> AccessibilityElement? {
        var hit: AXUIElement?
        let app = AXUIElementCreateApplication(processID)
        try Self.check(AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit))
        guard let hit else {
            return nil
        }
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(hit, kAXWindowAttribute as CFString, &value)
        return error == .success ? Self.element(value) : AccessibilityElement(hit)
    }

    public func state(of element: AccessibilityElement) throws(WindowFailure) -> WindowState {
        var copied: CFArray?
        try Self.check(AXUIElementCopyMultipleAttributeValues(
            element.reference,
            Self.stateAttributes as CFArray,
            AXCopyMultipleAttributeOptions(),
            &copied
        ))
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard let values = copied as? [AnyObject], values.count == Self.stateAttributes.count,
              Self.read(values[1], as: .cgPoint, into: &origin),
              Self.read(values[2], as: .cgSize, into: &size)
        else {
            throw .refused
        }
        return WindowState(
            element: element,
            title: values[0] as? String ?? "",
            frame: CGRect(origin: origin, size: size),
            canMove: isSettable(kAXPositionAttribute, of: element),
            canResize: isSettable(kAXSizeAttribute, of: element),
            isFullScreen: values[3] as? Bool ?? false,
            isSheet: values[4] as? String == kAXSheetRole
        )
    }

    public func setSize(_ size: CGSize, of element: AccessibilityElement) throws(WindowFailure) {
        var size = size
        try set(kAXSizeAttribute, to: AXValueCreate(.cgSize, &size), of: element)
    }

    public func setPosition(_ point: CGPoint, of element: AccessibilityElement) throws(WindowFailure) {
        var point = point
        try set(kAXPositionAttribute, to: AXValueCreate(.cgPoint, &point), of: element)
    }

    public func isEnhanced(_ processID: Int32) throws(WindowFailure) -> Bool {
        var value: CFTypeRef?
        let app = AXUIElementCreateApplication(processID)
        try Self.check(AXUIElementCopyAttributeValue(app, Self.enhancedInterface as CFString, &value))
        return value as? Bool ?? false
    }

    public func setEnhanced(_ isOn: Bool, of processID: Int32) throws(WindowFailure) {
        let app = AccessibilityElement(AXUIElementCreateApplication(processID))
        try set(Self.enhancedInterface, to: isOn as CFBoolean, of: app)
    }

    public func raise(_ element: AccessibilityElement, of processID: Int32) throws(WindowFailure) {
        try? set(kAXMainAttribute, to: kCFBooleanTrue, of: element)
        try Self.check(AXUIElementPerformAction(element.reference, kAXRaiseAction as CFString))
        let app = AccessibilityElement(AXUIElementCreateApplication(processID))
        try set(kAXFrontmostAttribute, to: kCFBooleanTrue, of: app)
    }

    private func isSettable(_ name: String, of element: AccessibilityElement) -> Bool {
        var isSettable = DarwinBoolean(false)
        let error = AXUIElementIsAttributeSettable(element.reference, name as CFString, &isSettable)
        return error != .success || isSettable.boolValue
    }

    private func set(
        _ name: String,
        to value: CFTypeRef?,
        of element: AccessibilityElement
    ) throws(WindowFailure) {
        guard let value else {
            throw .refused
        }
        AXUIElementSetMessagingTimeout(element.reference, Self.writeTimeoutSeconds)
        try Self.check(AXUIElementSetAttributeValue(element.reference, name as CFString, value))
    }

    private static func read(_ value: AnyObject, as type: AXValueType, into target: UnsafeMutableRawPointer) -> Bool {
        guard CFGetTypeID(value) == AXValueGetTypeID() else {
            return false
        }
        return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), type, target)
    }

    private static func element(_ value: AnyObject?) -> AccessibilityElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return nil
        }
        return AccessibilityElement(unsafeDowncast(value, to: AXUIElement.self))
    }

    private static func check(_ error: AXError) throws(WindowFailure) {
        switch error {
        case .success: return
        case .apiDisabled: throw .notAllowed
        case .cannotComplete: throw .noAnswer
        case .invalidUIElement: throw .gone
        default: throw .refused
        }
    }
}
