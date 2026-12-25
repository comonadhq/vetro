import CoreProtocol

public struct WindowPart: Equatable, Sendable {
    let element: AccessibilityElement
    var role = ""
    var subrole: String?
    var title = ""
    var text: String?
    var number: Double?
    var minimum: Double?
    var maximum: Double?
    var isEnabled = true
    var isModal = false
    var children: [AccessibilityElement] = []
}

enum WindowRules {
    static let sheet = "AXSheet"
    static let progress = "AXProgressIndicator"
    static let button = "AXButton"
    static let staticText = "AXStaticText"
    static let standardWindow = "AXStandardWindow"
    private static let checkBox = "AXCheckBox"
    private static let withNumber: Set<String> = [progress, checkBox, "AXSwitch"]
    private static let questionWindows: Set<String> = ["AXDialog", "AXSystemDialog"]
    private static let holders: Set<String> = [
        "AXGroup", "AXScrollArea", "AXSplitGroup", "AXLayoutArea", "AXLayoutItem", "AXToolbar", "AXTabGroup",
        "AXWindow", sheet
    ]
    private static let quiet: Set<String> = [
        "AXImage", checkBox, "AXDisclosureTriangle", "AXScrollBar", "AXSplitter", "AXValueIndicator", "AXLink"
    ]

    static func isProtected(_ front: FrontApp) -> Bool {
        front.isSystemPrompt || ProtectedApps.ownAnswers.contains(front.app.bundleID.value)
    }

    static func hasNumber(_ role: String) -> Bool {
        withNumber.contains(role)
    }

    static func isQuestion(_ window: WindowPart) -> Bool {
        window.isModal || window.role == sheet || questionWindows.contains(window.subrole ?? "")
    }

    static func holdsParts(_ part: WindowPart) -> Bool {
        holders.contains(part.role)
    }

    static func jobProgress(of part: WindowPart) -> JobProgress {
        let minimum = part.minimum ?? 0
        guard let number = part.number, let maximum = part.maximum, maximum > minimum else {
            return .working
        }
        let share = (number - minimum) / (maximum - minimum)
        guard share.isFinite else {
            return .working
        }
        return .percent(UInt8(min(max(share, 0), 1) * 100))
    }

    static func dialog(_ root: WindowPart, parts: [WindowPart], isProtected: Bool) -> DialogLook {
        let first = parts.first { $0.role == staticText && line(of: $0) != nil }
        let name = JobText(first.flatMap(line(of:)) ?? root.title)
        let message = JobText(
            parts.filter { $0.element != first?.element }.compactMap(line(of:)).joined(separator: "\n"),
            maxBytes: JobWireLimits.maxMessageBytes,
            keepsLines: true
        )
        let buttons = parts.filter { $0.role == button && $0.subrole == nil }
        let choices: DialogChoices = if isProtected {
            .openOnly(.protectedApp)
        } else if name.isCut || message.isCut {
            .openOnly(.tooLong)
        } else {
            choices(of: buttons, among: parts)
        }
        return DialogLook(
            root: root,
            title: name.value,
            message: message.value,
            choices: choices,
            parts: parts,
            buttons: choices.isOpenOnly ? [] : buttons
        )
    }

    private static func line(of part: WindowPart) -> String? {
        switch part.role {
        case staticText:
            let text = part.text ?? part.title
            return text.isEmpty ? nil : text
        case checkBox:
            return isClear(part) ? (part.number == 1 ? "☑ " : "☐ ") + part.title : nil
        default:
            return nil
        }
    }

    private static func isClear(_ part: WindowPart) -> Bool {
        part.role != checkBox || !part.title.isEmpty && (part.number == 0 || part.number == 1)
    }

    private static func choices(of buttons: [WindowPart], among parts: [WindowPart]) -> DialogChoices {
        let isPlain = parts.allSatisfy { part in
            holdsParts(part) || quiet.contains(part.role) || part.role == button || part.role == staticText
        } && parts.allSatisfy(isClear)
        let titles = buttons.map { JobText($0.title) }
        guard isPlain, !titles.contains(where: \.isCut), Set(titles.map(\.value)).count == titles.count else {
            return .openOnly(.needsMore)
        }
        let answers = zip(titles, buttons).compactMap { title, part in
            try? DialogButton(title: title.value, isEnabled: part.isEnabled)
        }
        guard answers.count == buttons.count, JobWireLimits.buttonCount.contains(answers.count) else {
            return .openOnly(.needsMore)
        }
        return .buttons(answers)
    }
}

private extension DialogChoices {
    var isOpenOnly: Bool {
        if case .openOnly = self { true } else { false }
    }
}

public struct DialogLook: Equatable, Sendable {
    let root: WindowPart
    public let title: String
    public let message: String
    public let choices: DialogChoices
    let parts: [WindowPart]
    let buttons: [WindowPart]

    func hasTheSameParts(as other: Self) -> Bool {
        root.element == other.root.element && parts.map(\.element) == other.parts.map(\.element)
    }
}

public enum JobLook: Equatable, Sendable {
    case running(title: String, JobProgress?, isInAnotherWindow: Bool = false)
    case notVisible(title: String, JobProgress?)
    case asks(title: String, DialogLook, isInAnotherWindow: Bool = false)
    case windowClosed
    case appQuit
    case notResponding
    case accessNeeded
}
