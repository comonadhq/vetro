import CoreGraphics

public struct FocusedWindow: Equatable, Sendable {
    let element: AccessibilityElement
    public let frame: CGRect?
}

public struct FocusedElement: Equatable, Sendable {
    let element: AccessibilityElement
    var role = ""
    var subrole: String?
    var isEditable = false
    var frame: CGRect?
    var cursor: CGRect?
    var hasSelection = false
    var window: FocusedWindow?
}

public struct FocusWatch: Sendable {
    public let stop: @Sendable () -> Void

    public init(stop: @escaping @Sendable () -> Void) {
        self.stop = stop
    }
}

public protocol TextFocusPort: Sendable {
    func focusedElement(of processID: Int32) throws(AccessibilityFailure) -> FocusedElement?
    func watchFocus(
        of processID: Int32,
        onChange: @escaping @Sendable () -> Void
    ) throws(AccessibilityFailure) -> FocusWatch
}

public struct FocusedTextField: Equatable, Sendable {
    public let processID: Int32
    public let element: AccessibilityElement
    public let window: FocusedWindow?
    public let isOneLine: Bool
    public let hasSelection: Bool
    public let frame: CGRect?
    public let place: CGRect?

    public func isSame(as other: Self) -> Bool {
        element == other.element || (isInSameWindow(as: other) && isInSamePlace(as: other))
    }
}

extension FocusedTextField {
    private func isInSameWindow(as other: Self) -> Bool {
        processID == other.processID && window?.element == other.window?.element
    }

    private func isInSamePlace(as other: Self) -> Bool {
        frame != nil && frame == other.frame && isOneLine == other.isOneLine
    }
}

public enum TextFocusReading: Equatable, Sendable {
    case noField
    case password(FocusedTextField)
    case field(FocusedTextField)

    public var isPassword: Bool {
        if case .password = self { true } else { false }
    }
}

enum TextFocusRules {
    private static let fieldRoles: Set<String> = [
        "AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXWebArea"
    ]
    private static let tallestLine: CGFloat = 100

    static func reading(of focused: FocusedElement?, in processID: Int32, isTerminal: Bool) -> TextFocusReading {
        guard let focused, fieldRoles.contains(focused.role) else {
            return .noField
        }
        let frame = focused.frame.map { visiblePart(of: $0, in: focused.window?.frame) }
        if focused.subrole == "AXSecureTextField" {
            return .password(FocusedTextField(
                processID: processID,
                element: focused.element,
                window: focused.window,
                isOneLine: true,
                hasSelection: focused.hasSelection,
                frame: frame,
                place: place(cursor: focused.cursor, frame: frame)
            ))
        }
        guard focused.isEditable || (isTerminal && focused.role == "AXTextArea") else {
            return .noField
        }
        return .field(FocusedTextField(
            processID: processID,
            element: focused.element,
            window: focused.window,
            isOneLine: focused.role == "AXTextField" || focused.role == "AXComboBox" || focused.role == "AXSearchField",
            hasSelection: focused.hasSelection,
            frame: frame,
            place: place(cursor: focused.cursor, frame: frame)
        ))
    }

    private static func visiblePart(of frame: CGRect, in window: CGRect?) -> CGRect {
        let visible = window.map(frame.intersection) ?? frame
        return visible.isEmpty ? frame : visible
    }

    private static func place(cursor: CGRect?, frame: CGRect?) -> CGRect? {
        if let cursor, cursor.height > 0, frame.map({ touches(cursor, $0) }) ?? true {
            return cursor
        }
        return frame.flatMap { $0.height > 0 && $0.height <= tallestLine ? $0 : nil }
    }

    private static func touches(_ cursor: CGRect, _ frame: CGRect) -> Bool {
        cursor.minX <= frame.maxX && cursor.maxX >= frame.minX
            && cursor.minY < frame.maxY && cursor.maxY > frame.minY
    }
}
