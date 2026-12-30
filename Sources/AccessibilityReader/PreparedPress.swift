import CoreProtocol

public enum MenuPreparation: Sendable {
    case ready(PreparedPress)
    case refused(MenuRunOutcome)
}

public struct PreparedPress: Sendable {
    public struct FieldGuard: Equatable, Sendable {
        public let element: AccessibilityElement
        public let state: FieldEditState
        public let isUnedited: (@Sendable () -> Bool)?

        public init(
            element: AccessibilityElement,
            state: FieldEditState,
            isUnedited: (@Sendable () -> Bool)? = nil
        ) {
            self.element = element
            self.state = state
            self.isUnedited = isUnedited
        }

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.element == rhs.element && lhs.state == rhs.state
        }
    }

    let node: MenuNode
    let processID: Int32
    public let focusedWindow: AccessibilityElement?
    public let requiredField: FieldGuard?
    public var shortcut: MenuShortcut? { MenuShortcutParser.shortcut(from: node.shortcut) }
    let port: any AccessibilityPort

    public func stillMatches(_ earlier: Self) -> Bool {
        processID == earlier.processID && node.element == earlier.node.element
            && node.title == earlier.node.title && node.action == earlier.node.action
            && node.shortcut == earlier.node.shortcut
            && focusedWindow == earlier.focusedWindow
            && requiredField == earlier.requiredField
    }

    public func refusal() -> MenuRunOutcome? {
        do {
            return try refusalNow()
        } catch {
            return .refusal(for: error)
        }
    }

    public func perform() -> MenuRunOutcome {
        do {
            if let blocked = try refusalNow() {
                return blocked
            }
            try port.press(node.element)
            return .pressed
        } catch {
            return error == .noAnswer ? .unconfirmed : .refusal(for: error)
        }
    }

    private func refusalNow() throws(AccessibilityFailure) -> MenuRunOutcome? {
        guard try port.isFrontmost(processID), try port.focusedWindow(of: processID) == focusedWindow else {
            return .appNotInFront
        }
        let now = try port.menuNode(node.element)
        guard now.title == node.title, now.action == node.action, now.shortcut == node.shortcut else {
            return .commandNotFound
        }
        guard now.isEnabled else { return .commandOff }
        if let requiredField {
            if let isUnedited = requiredField.isUnedited, !isUnedited() {
                return .commandNotFound
            }
            guard try port.fieldEditState(of: requiredField.element) == requiredField.state else {
                return .commandNotFound
            }
        }
        return nil
    }
}

extension MenuRunOutcome {
    static func refusal(for failure: AccessibilityFailure) -> Self {
        switch failure {
        case .notAllowed: .accessNeeded
        case .noAnswer: .notResponding
        case .gone: .commandNotFound
        }
    }
}
