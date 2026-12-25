import ApplicationServices
import Foundation

private final class FocusObserver: @unchecked Sendable {
    private let onChange: @Sendable () -> Void
    private var observer: AXObserver?

    init(processID: Int32, onChange: @escaping @Sendable () -> Void) throws(AccessibilityFailure) {
        self.onChange = onChange
        let callback: AXObserverCallback = { _, _, _, context in
            if let context {
                Unmanaged<FocusObserver>.fromOpaque(context).takeUnretainedValue().onChange()
            }
        }
        try SystemAccessibilityPort.check(AXObserverCreate(processID, callback, &observer))
        guard let observer else {
            throw .gone
        }
        let app = AXUIElementCreateApplication(processID)
        let context = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXFocusedUIElementChangedNotification, kAXFocusedWindowChangedNotification] {
            try SystemAccessibilityPort.check(AXObserverAddNotification(observer, app, name as CFString, context))
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    func stop() {
        if let observer {
            CFRunLoopSourceInvalidate(AXObserverGetRunLoopSource(observer))
        }
    }

    deinit {
        stop()
    }
}

extension SystemAccessibilityPort: TextFocusPort {
    private static let focusAttributes = [
        kAXRoleAttribute,
        kAXSubroleAttribute,
        kAXPositionAttribute,
        kAXSizeAttribute,
        kAXSelectedTextRangeAttribute,
        kAXWindowAttribute
    ]

    public func focusedElement(of processID: Int32) throws(AccessibilityFailure) -> FocusedElement? {
        let app = AXUIElementCreateApplication(processID)
        try wakeWebPages(of: app)
        guard let element = try Self.element(attribute(kAXFocusedUIElementAttribute, of: app)) else {
            return nil
        }
        let values = try copyValues(Self.focusAttributes, of: element)
        let selection = Self.value(values[4], .cfRange, CFRange())
        return FocusedElement(
            element: element,
            role: values[0] as? String ?? "",
            subrole: values[1] as? String,
            isEditable: isSettable(kAXValueAttribute, of: element),
            frame: Self.frame(origin: values[2], size: values[3]),
            cursor: selection.flatMap { cursor(after: $0, in: element) },
            hasSelection: selection.map(Self.isText) ?? false,
            window: Self.element(values[5]).map { FocusedWindow(element: $0, frame: frame(of: $0)) }
        )
    }

    private func frame(of window: AccessibilityElement) -> CGRect? {
        let values = try? copyValues([kAXPositionAttribute, kAXSizeAttribute], of: window)
        return values.flatMap { Self.frame(origin: $0[0], size: $0[1]) }
    }

    private static func frame(origin: AnyObject, size: AnyObject) -> CGRect? {
        value(origin, .cgPoint, CGPoint.zero).flatMap { origin in
            value(size, .cgSize, CGSize.zero).map { CGRect(origin: origin, size: $0) }
        }
    }

    public func watchFocus(
        of processID: Int32,
        onChange: @escaping @Sendable () -> Void
    ) throws(AccessibilityFailure) -> FocusWatch {
        let observer = try FocusObserver(processID: processID, onChange: onChange)
        return FocusWatch { observer.stop() }
    }

    private func wakeWebPages(of app: AXUIElement) throws(AccessibilityFailure) {
        _ = try attribute(kAXRoleAttribute, of: app)
    }

    private func isSettable(_ name: String, of element: AccessibilityElement) -> Bool {
        var isSettable: DarwinBoolean = false
        let error = AXUIElementIsAttributeSettable(element.reference, name as CFString, &isSettable)
        return error == .success && isSettable.boolValue
    }

    private func cursor(after selection: CFRange, in element: AccessibilityElement) -> CGRect? {
        guard var end = Self.end(of: selection), let range = AXValueCreate(.cfRange, &end) else {
            return nil
        }
        var bounds: CFTypeRef?
        let error = AXUIElementCopyParameterizedAttributeValue(
            element.reference,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            range,
            &bounds
        )
        return error == .success ? bounds.flatMap { Self.value($0, .cgRect, CGRect.zero) } : nil
    }

    static func isText(_ selection: CFRange) -> Bool {
        selection.length > 0 && end(of: selection) != nil
    }

    static func end(of selection: CFRange) -> CFRange? {
        let (end, isTooLarge) = selection.location.addingReportingOverflow(selection.length)
        guard selection.location >= 0, selection.length >= 0, !isTooLarge else {
            return nil
        }
        return CFRange(location: end, length: 0)
    }

    private static func value<Value: BitwiseCopyable>(_ raw: AnyObject, _ type: AXValueType, _ empty: Value) -> Value? {
        guard CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        var value = empty
        return AXValueGetValue(unsafeDowncast(raw, to: AXValue.self), type, &value) ? value : nil
    }
}
