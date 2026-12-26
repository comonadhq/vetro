import CoreGraphics
import CoreProtocol

public struct PointPart: Equatable, Sendable {
    let role: String
    let subrole: String?
    let frame: CGRect?
    let closeButtonFrame: CGRect?

    public init(role: String, subrole: String? = nil, frame: CGRect? = nil, closeButtonFrame: CGRect? = nil) {
        self.role = role
        self.subrole = subrole
        self.frame = frame
        self.closeButtonFrame = closeButtonFrame
    }

    func hasTitle(at point: CGPoint) -> Bool {
        guard let frame, let closeButtonFrame, frame.contains(closeButtonFrame), frame.contains(point) else {
            return false
        }
        return point.y - frame.minY <= 2 * (closeButtonFrame.midY - frame.minY)
    }
}

enum PointKindRules {
    static let maxLevels = 40

    private static let secureField = "AXSecureTextField"
    private static let movable: Set = ["AXSlider", "AXHandle", "AXGrowArea"]
    private static let fields: Set = ["AXTextArea", "AXTextField", "AXComboBox"]
    private static let controls: Set = [
        "AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton",
        "AXDisclosureTriangle", "AXIncrementor", "AXColorWell", "AXMenuItem", "AXMenuBarItem", "AXDockItem"
    ]
    private static let lists: Set = [
        "AXRow", "AXCell", "AXTable", "AXOutline", "AXList", "AXBrowser", "AXGrid", "AXMenu", "AXMenuBar"
    ]
    private static let canvases: Set = ["AXLayoutItem", "AXLayoutArea"]
    private static let areas: Set = ["AXWebArea", "AXScrollArea"]
    private static let windows: Set = ["AXWindow", "AXSheet"]

    static func isSelected(_ character: Int, from start: Int, count: Int) -> Bool {
        start >= 0 && character >= start && character - start < count
    }

    static func isField(_ role: String) -> Bool {
        fields.contains(role)
    }

    private struct Notes {
        var hasThumb = false
        var hasField = false
        var hasControl = false
        var hasDivider = false
        var hasToolbar = false

        mutating func add(_ role: String) {
            hasThumb = hasThumb || role == "AXValueIndicator"
            hasField = hasField || fields.contains(role)
            hasControl = hasControl || controls.contains(role)
            hasDivider = hasDivider || role == "AXSplitter"
            hasToolbar = hasToolbar || role == "AXToolbar"
        }
    }

    struct Walk {
        let point: CGPoint
        let isShownWindow: Bool
        private var notes = Notes()
        private var count = 0

        init(point: CGPoint, isShownWindow: Bool) {
            self.point = point
            self.isShownWindow = isShownWindow
        }

        var isTooLong: Bool {
            count >= maxLevels
        }

        var kindAtTheTop: PointKind {
            notes.hasField && !isTooLong ? .text : .unknown
        }

        mutating func step(to part: PointPart) -> Step {
            guard part.subrole != secureField else {
                return .secret
            }
            if let kind = kind(of: part, at: point, after: notes, isShownWindow: isShownWindow) {
                return .decided(kind)
            }
            notes.add(part.role)
            count += 1
            return .goesOn
        }
    }

    enum Step: Equatable {
        case goesOn
        case decided(PointKind)
        case secret
    }

    private static func kind(
        of part: PointPart,
        at point: CGPoint,
        after notes: Notes,
        isShownWindow: Bool
    ) -> PointKind? {
        switch part.role {
        case "AXScrollBar": notes.hasThumb ? .movable : .page
        case movable.contains: .movable
        case lists.contains: .page
        case canvases.contains: notes.hasField ? .text : .movable
        case areas.contains: notes.hasField ? .text : notes.hasDivider ? .movable : .page
        case "AXToolbar" where notes.hasField: .text
        case "AXToolbar" where notes.hasControl: .page
        case windows.contains: windowKind(part, at: point, after: notes, isShownWindow: isShownWindow)
        default: nil
        }
    }

    private static func windowKind(
        _ window: PointPart,
        at point: CGPoint,
        after notes: Notes,
        isShownWindow: Bool
    ) -> PointKind {
        if notes.hasField {
            return .text
        }
        if notes.hasDivider {
            return .handle
        }
        if notes.hasControl {
            return .page
        }
        guard notes.hasToolbar || window.hasTitle(at: point) else {
            return .unknown
        }
        return isShownWindow ? .page : .handle
    }
}

private func ~= (matches: (String) -> Bool, role: String) -> Bool {
    matches(role)
}
