import Foundation

extension HostSessionController {
    static let keyboardShortcutsSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"
    )

    var hasVisibleGestureShortcutAlert: Bool {
        gestureShortcutCheckResult.hasAlert && !isGestureShortcutWarningDismissed
    }

    var hasDismissedGestureShortcutAlert: Bool {
        gestureShortcutCheckResult.hasAlert && isGestureShortcutWarningDismissed
    }

    var gestureShortcutMenuSummary: String? {
        switch gestureShortcutCheckResult {
        case .unchecked, .allMatching:
            return nil
        case let .warnings(warnings):
            guard let first = warnings.first else {
                return nil
            }
            if warnings.count == 1 {
                return first.detailMessage
            }
            let names = warnings.map(\.gestureName).joined(separator: ", ")
            return "\(warnings.count) macOS gesture shortcuts are off or remapped (\(names)). "
                + "Open Permissions in Settings for the combinations Vetro sends."
        case let .failed(message):
            return message
        }
    }

    func recheckGestureShortcuts() {
        let previous = gestureShortcutCheckResult
        let next = HostGestureShortcutChecker.evaluate(gestureShortcutReader.readSymbolicHotKeys())
        gestureShortcutCheckResult = next
        if !next.hasAlert {
            isGestureShortcutWarningDismissed = false
        } else if next != previous {
            isGestureShortcutWarningDismissed = false
        }
    }

    func dismissGestureShortcutWarning() {
        guard gestureShortcutCheckResult.hasAlert else {
            return
        }
        isGestureShortcutWarningDismissed = true
    }

    func reopenGestureShortcutWarning() {
        isGestureShortcutWarningDismissed = false
    }
}
