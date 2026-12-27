import CoreProtocol

public extension AccessibilityReader {
    func companionField(_ field: FocusedTextField) -> CompanionField? {
        guard let focusPort else { return nil }
        return CompanionField(field: field, focus: focusPort, port: port)
    }
}

public struct CompanionField: Sendable {
    let field: FocusedTextField
    let focus: any TextFocusPort
    let port: any AccessibilityPort

    public func insert(_ words: AskText, while allowed: @Sendable () -> Bool) -> CompanionResult {
        do {
            let deadline = port.now + AccessibilityReader.lastLookBudget
            guard allowed(), try port.isFrontmost(field.processID),
                  let current = try focus.focusedElement(of: field.processID),
                  case let .field(target) = TextFocusRules.reading(of: current, in: field.processID, isTerminal: false),
                  target.element == field.element, target.window == field.window, target.frame == field.frame,
                  !target.hasSelection, let frame = target.frame, !frame.isEmpty,
                  try port.isOnTop(field.element, at: .init(x: frame.midX, y: frame.midY), until: deadline),
                  try port.isFrontmost(field.processID), port.now < deadline, allowed() else { return .needsField }
            try port.append(words.value, to: field.element)
            return .inserted
        } catch {
            return error == .noAnswer ? .unconfirmed : .needsField
        }
    }
}
