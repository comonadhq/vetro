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
        kAXChildrenAttribute,
        kAXIdentifierAttribute,
        kAXHelpAttribute
    ]

    func screenPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> ScreenPart {
        let values = try copyValues(Self.screenAttributes, of: element)
        let role = values[0] as? String ?? ""
        return try ScreenPart(
            element: element,
            role: role,
            subrole: values[1] as? String,
            identifier: values[9] as? String,
            title: values[2] as? String ?? "",
            help: values[3] as? String ?? "",
            axHelp: values[10] as? String ?? "",
            placeholder: values[4] as? String ?? "",
            number: WindowRules.hasNumber(role) || role == "AXScrollBar" ? number(of: element) : nil,
            isEnabled: values[5] as? Bool ?? true,
            frame: Self.frame(position: values[6], size: values[7]),
            children: (values[8] as? [AnyObject] ?? []).compactMap(Self.element)
        )
    }

    func helpText(_ element: AccessibilityElement) throws(AccessibilityFailure) -> String? {
        try attribute(kAXHelpAttribute, of: element.reference) as? String
    }

    func pageLoaded(_ element: AccessibilityElement) throws(AccessibilityFailure) -> Bool? {
        if let loaded = try? attribute(kAXLoadedAttribute, of: element.reference) as? Bool { return loaded }
        let fraction = try attribute(kAXLoadingProgressAttribute, of: element.reference) as? Double
        return fraction.map { $0 == 1 }
    }

    func linkDestination(_ element: AccessibilityElement) throws(AccessibilityFailure) -> URL? {
        try attribute(kAXURLAttribute, of: element.reference) as? URL
    }

    func selectedFileURLs(in processID: Int32) throws(AccessibilityFailure) -> SelectedFilesResult {
        let app = AXUIElementCreateApplication(processID)
        guard let rawFocused = try attribute(kAXFocusedUIElementAttribute, of: app),
              let focused = Self.element(rawFocused),
              let rawSelected = try? attribute(kAXSelectedChildrenAttribute, of: focused.reference) as? [AnyObject]
        else { return .files([]) }
        guard rawSelected.count <= 50 else { return .tooMany }
        var urls: [URL] = []
        var seen: Set<String> = []
        for rawChild in rawSelected {
            guard let child = Self.element(rawChild) else { continue }
            let direct = try? attribute(kAXURLAttribute, of: child.reference) as? URL
            let nested: URL? = if direct != nil {
                direct
            } else if let children = try? attribute(kAXChildrenAttribute, of: child.reference) as? [AnyObject] {
                children.prefix(8).compactMap(Self.element).compactMap {
                    try? self.attribute(kAXURLAttribute, of: $0.reference) as? URL
                }.first
            } else {
                nil
            }
            guard let url = nested, url.isFileURL else { continue }
            let key = url.standardizedFileURL.path(percentEncoded: false)
            if seen.insert(key).inserted { urls.append(url) }
        }
        return .files(urls)
    }

    func moveScrollBar(_ element: AccessibilityElement, to fraction: Double) throws(AccessibilityFailure) {
        guard (0 ... 1).contains(fraction) else { throw .gone }
        try Self.check(AXUIElementSetAttributeValue(
            element.reference,
            kAXValueAttribute as CFString,
            fraction as CFNumber
        ))
    }

    func element(at point: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement? {
        try element(at: point, in: ListedWindow.onScreen(), ownPID: getpid())
    }

    func insertAtEnd(
        _ text: String,
        to element: AccessibilityElement
    ) throws(AccessibilityFailure) -> (before: Int, after: Int?) {
        let field = element.reference
        try Self.check(AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue))
        guard let count = try attribute(kAXNumberOfCharactersAttribute, of: field) as? Int, count >= 0,
              let end = Self.value(of: CFRange(location: count, length: 0))
        else {
            throw .gone
        }
        try Self.check(AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, end))
        guard let place = try attribute(kAXSelectedTextRangeAttribute, of: field), CFEqual(place, end) else {
            throw .gone
        }
        try Self.check(AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString))
        let after = try? attribute(kAXNumberOfCharactersAttribute, of: field) as? Int
        return (count, after)
    }

    func fieldEditState(of element: AccessibilityElement) throws(AccessibilityFailure) -> FieldEditState? {
        let field = element.reference
        guard let count = try attribute(kAXNumberOfCharactersAttribute, of: field) as? Int, count >= 0 else {
            return nil
        }
        let focused = (try? attribute(kAXFocusedAttribute, of: field) as? Bool) ?? false
        var caret: Int?
        if let raw = try? attribute(kAXSelectedTextRangeAttribute, of: field),
           CFGetTypeID(raw) == AXValueGetTypeID() {
            var range = CFRange()
            if AXValueGetValue(unsafeDowncast(raw, to: AXValue.self), .cfRange, &range), range.length == 0 {
                caret = range.location
            }
        }
        return FieldEditState(isFocused: focused, characters: count, caret: caret)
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

extension SystemAccessibilityPort {
    func element(
        at point: CGPoint,
        in windows: [ListedWindow],
        ownPID: Int32
    ) throws(AccessibilityFailure) -> AccessibilityElement? {
        try owner(at: point, in: windows, ownPID: ownPID)
            .element(at: point, timeoutSeconds: Self.answerTimeoutSeconds)
    }

    func owner(at point: CGPoint, in windows: [ListedWindow], ownPID: Int32) -> PointOwner {
        PointOwner.owner(at: point, in: windows, ownPID: ownPID, leavingOut: leavesOut)
    }
}
