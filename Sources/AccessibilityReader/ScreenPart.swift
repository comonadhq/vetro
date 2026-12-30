import AskEngine
import CoreGraphics
import CoreProtocol

public struct ScreenPart: Equatable, Sendable {
    let element: AccessibilityElement
    var role = ""
    var subrole: String?
    var identifier: String?
    var title = ""
    var help = ""
    var axHelp = ""
    var placeholder = ""
    var number: Double?
    var isEnabled = true
    var frame: CGRect?
    var children: [AccessibilityElement] = []
}

struct ScreenText: Equatable, Sendable {
    let element: AccessibilityElement
    let text: String
}

struct ScreenQuestion: Equatable, Sendable {
    var parts: [ScreenPart] = []
    var texts: [ScreenText] = []
}

extension ScreenPart {
    var windowTitle: String? {
        guard role == "AXWindow", !title.isEmpty, title.utf8.count <= JobWireLimits.maxNameBytes else { return nil }
        let name = JobText(title)
        return name.value.isEmpty ? nil : name.value
    }

    var withoutState: Self {
        var part = self
        part.number = nil
        if ScreenRules.isControl(self) {
            (part.isEnabled, part.frame, part.children) = (true, nil, [])
        }
        return part
    }
}

public struct UnnamedButton: Sendable {
    let part: ScreenPart
    public let frame: CGRect

    init?(_ part: ScreenPart) {
        guard part.role == "AXButton", part.subrole == nil, part.isEnabled, part.children.isEmpty,
              part.title.isEmpty, part.help.isEmpty, part.placeholder.isEmpty,
              let frame = part.frame, (12 ... 440).contains(frame.width), (10 ... 100).contains(frame.height)
        else { return nil }
        self.part = part
        self.frame = frame
    }
}

public struct ScreenLook: Sendable {
    public struct WindowReference: Equatable, Sendable {
        let process: Int32
        let element: AccessibilityElement
        let title: String?
    }

    public let unnamedButtons: [UnnamedButton]
    public let reading: ScreenReading
    let containsPage: Bool
    public let window: WindowReference?
    public var windowTitle: String? { window?.title }
    let processID: Int32
    public let focusedWindow: AccessibilityElement
    public func matchesFocusedWindow(_ element: AccessibilityElement) -> Bool { focusedWindow == element }

    public func element(for control: ScreenControl) -> AccessibilityElement? {
        guard parts.indices.contains(control.id), reading.controls.contains(control) else { return nil }
        return parts[control.id].element
    }

    public func control(withElement element: AccessibilityElement) -> ScreenControl? {
        guard let index = parts.firstIndex(where: { $0.element == element }) else { return nil }
        return reading.controls.first { $0.id == index }
    }

    let parts: [ScreenPart]
    let ancestorRoles: [[String]]
    public let windowFrame: CGRect?
    public let question: AccessibilityElement?
    let questionParts: ScreenQuestion

    public func matches(_ other: Self, control: ScreenControl) -> Bool {
        processID == other.processID && focusedWindow == other.focusedWindow && window == other.window
            && reading == other.reading && parts == other.parts
            && question == nil && other.question == nil && reading.controls.contains(control)
    }

    public func frame(of control: ScreenControl) -> CGRect? {
        parts.indices.contains(control.id) ? parts[control.id].frame : nil
    }

    public func relocated(_ control: ScreenControl, from earlier: Self) -> ScreenControl? {
        guard let window, earlier.window == window, earlier.reading.app == reading.app,
              earlier.reading.controls.contains(control), earlier.parts.indices.contains(control.id),
              reading.isComplete, !reading.isQuestion, !reading.hasWebContent
        else { return nil }
        if let current = uniqueNativeControl(named: control.name), parts.indices.contains(current.id),
           earlier.uniqueNativeControl(named: control.name) == control {
            var original = earlier.parts[control.id]
            let latest = parts[current.id]
            if original.frame != latest.frame {
                original.frame = latest.frame
                if original == latest { return current }
            }
        }
        guard let target = earlier.locator(for: control), let identifier = target.identifier,
              case let .unique(matched, score) = match(target, where: { candidate, candidateLocator in
                  candidate.kind == control.kind && candidateLocator.identifier == identifier
              }),
              score >= AXLocatorMatcher.relocationScore,
              parts.indices.contains(matched.id)
        else { return nil }
        let oldPart = earlier.parts[control.id]
        let newPart = parts[matched.id]
        guard oldPart.frame != newPart.frame || control.name != matched.name || oldPart.element != newPart.element
        else { return nil }
        return matched
    }

    private func uniqueNativeControl(named name: String) -> ScreenControl? {
        guard reading.isComplete, !reading.isQuestion, !reading.hasWebContent else { return nil }
        let items = reading.controls.filter { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
        return items.count == 1 ? items.first : nil
    }
}

public enum ScreenAnswer: Sendable {
    case read(ScreenLook)
    case refused(AskEnd)
}

enum ScreenRules {
    static let webArea = "AXWebArea"
    private static let pageTab = "AXTabButton"
    private static let secureField = "AXSecureTextField"
    private static let kinds: [String: AskTargetKind] = [
        "AXButton": .button,
        "AXMenuButton": .menu,
        "AXPopUpButton": .menu,
        "AXLink": .link,
        "AXCheckBox": .onOffSwitch,
        "AXSwitch": .onOffSwitch,
        "AXRadioButton": .tab,
        "AXTextField": .field,
        "AXTextArea": .field,
        "AXComboBox": .field,
        "AXSearchField": .field
    ]
    private static let windowButtons: Set<String> = [
        "AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton"
    ]
    private static let endless: Set<String> = [
        "AXStaticText",
        "AXImage",
        "AXScrollBar",
        "AXSplitter",
        "AXValueIndicator"
    ]

    static func control(_ part: ScreenPart, id: Int, isInBrowser: Bool, isMadeByPage: Bool) -> ScreenControl? {
        guard let kind = kinds[part.role], part.isEnabled, let frame = part.frame, frame.width > 1, frame.height > 1,
              part.subrole != secureField, !windowButtons.contains(part.subrole ?? "")
        else {
            return nil
        }
        let name = [part.title, part.help, part.placeholder].map { JobText($0) }.first { !$0.value.isEmpty }
        guard let name, !name.isCut else {
            return nil
        }
        return ScreenControl(
            id: id,
            name: name.value,
            kind: kind,
            isOn: kind == .onOffSwitch ? position(part.number) : nil,
            isInWebPage: isMadeByPage || isInBrowser && part.subrole == pageTab,
            isMadeByPage: isMadeByPage,
            isRadio: kind == .tab && part.subrole != pageTab
        )
    }

    private static func position(_ number: Double?) -> Bool? {
        switch number {
        case 0: false
        case 1: true
        default: nil
        }
    }

    static func isControl(_ part: ScreenPart) -> Bool {
        kinds[part.role] != nil
    }

    static func hasWords(_ part: ScreenPart) -> Bool {
        !endless.contains(part.role)
    }

    static func hasParts(_ part: ScreenPart) -> Bool {
        !isControl(part) && hasWords(part)
    }
}
