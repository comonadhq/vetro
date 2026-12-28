import CoreProtocol

public enum MenuPreparation: Sendable {
    case ready(PreparedPress)
    case refused(MenuRunOutcome)
}

public struct PreparedPress: Sendable {
    let node: MenuNode
    let processID: Int32
    let port: any AccessibilityPort

    public func stillMatches(_ earlier: Self) -> Bool {
        processID == earlier.processID && node.element == earlier.node.element
            && node.title == earlier.node.title && node.action == earlier.node.action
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
            try port.press(node.element)
            return .pressed
        } catch {
            return error == .noAnswer ? .unconfirmed : .refusal(for: error)
        }
    }

    private func refusalNow() throws(AccessibilityFailure) -> MenuRunOutcome? {
        guard try port.isFrontmost(processID) else {
            return .appNotInFront
        }
        let now = try port.menuNode(node.element)
        guard now.title == node.title, now.action == node.action else {
            return .commandNotFound
        }
        return now.isEnabled ? nil : .commandOff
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
