import ApplicationServices
import Synchronization
@testable import AccessibilityReader

final class FakeFocus: TextFocusPort {
    struct State {
        var focused: FocusedElement?
        var failure: AccessibilityFailure?
        var watchFailures: [AccessibilityFailure] = []
        var readCount = 0
        var watchedProcesses: [Int32] = []
        var stoppedProcesses: [Int32] = []
        var onChange: (@Sendable () -> Void)?
    }

    let state = Mutex(State())

    static func element(_ id: Int32) -> AccessibilityElement {
        AccessibilityElement(AXUIElementCreateApplication(200_000 + id))
    }

    func focus(
        _ id: Int32,
        role: String = "AXTextField",
        subrole: String? = nil,
        isEditable: Bool = true,
        frame: CGRect? = CGRect(x: 100, y: 200, width: 300, height: 24),
        cursor: CGRect? = nil,
        hasSelection: Bool = false,
        window: FocusedWindow? = nil
    ) {
        state.withLock {
            $0.focused = FocusedElement(
                element: Self.element(id),
                role: role,
                subrole: subrole,
                isEditable: isEditable,
                frame: frame,
                cursor: cursor,
                hasSelection: hasSelection,
                window: window
            )
        }
        report()
    }

    func blur() {
        state.withLock { $0.focused = nil }
        report()
    }

    func report() {
        state.withLock { $0.onChange }?()
    }

    func focusedElement(of _: Int32) throws(AccessibilityFailure) -> FocusedElement? {
        let (focused, failure) = state.withLock {
            $0.readCount += 1
            return ($0.focused, $0.failure)
        }
        if let failure {
            throw failure
        }
        return focused
    }

    func watchFocus(
        of processID: Int32,
        onChange: @escaping @Sendable () -> Void
    ) throws(AccessibilityFailure) -> FocusWatch {
        let failure = state.withLock { state -> AccessibilityFailure? in
            state.watchedProcesses.append(processID)
            guard state.watchFailures.isEmpty else {
                return state.watchFailures.removeFirst()
            }
            state.onChange = onChange
            return nil
        }
        if let failure {
            throw failure
        }
        return FocusWatch { [weak self] in
            self?.state.withLock { $0.stoppedProcesses.append(processID) }
        }
    }
}
