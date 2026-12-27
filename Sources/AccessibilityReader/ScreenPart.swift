import AskEngine
import CoreGraphics
import CoreProtocol

public struct ScreenPart: Equatable, Sendable {
    let element: AccessibilityElement
    var role = ""
    var subrole: String?
    var title = ""
    var help = ""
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
    public let unnamedButtons: [UnnamedButton]
    public let reading: ScreenReading
    let processID: Int32
    let parts: [ScreenPart]
    let question: AccessibilityElement?
    let questionParts: ScreenQuestion

    public func frame(of control: ScreenControl) -> CGRect? {
        parts.indices.contains(control.id) ? parts[control.id].frame : nil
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
            isMadeByPage: isMadeByPage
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
