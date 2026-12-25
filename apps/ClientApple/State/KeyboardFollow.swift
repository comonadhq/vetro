struct KeyboardFollow: Equatable, Sendable {
    enum Step: Equatable, Sendable {
        case open
        case close
    }

    struct Situation: Equatable, Sendable {
        let isKeyboardShown: Bool
        let canOpen: Bool
    }

    private(set) var field: UInt32?
    private(set) var closedField: UInt32?
    private(set) var isOpenByItself = false
    private var comesBack = false

    mutating func connectionLost() {
        comesBack = comesBack || isOpenByItself || (field != nil && closedField == nil)
    }

    mutating func startWithFocus(on first: UInt32?) {
        field = first
        closedField = comesBack ? nil : first
        comesBack = false
    }

    mutating func focusMoved(to next: UInt32?) {
        field = next
        if next != closedField {
            closedField = nil
        }
    }

    mutating func personChangedKeyboard(isShown: Bool) {
        isOpenByItself = false
        comesBack = false
        closedField = isShown ? nil : field
    }

    mutating func step(in situation: Situation) -> Step? {
        if field != nil {
            guard !situation.isKeyboardShown, situation.canOpen, closedField == nil else {
                return nil
            }
            isOpenByItself = true
            return .open
        }
        guard isOpenByItself else {
            return nil
        }
        isOpenByItself = false
        return situation.isKeyboardShown ? .close : nil
    }
}
