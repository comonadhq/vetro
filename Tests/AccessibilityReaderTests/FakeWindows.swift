import ApplicationServices
import CoreProtocol
import Synchronization
@testable import AccessibilityReader

struct FakePart: Sendable {
    var role: String
    var title = ""
    var text: String?
    var number: Double?
    var maximum: Double?
    var isEnabled = true
    var isModal = false
    var subrole: String?
    var parts: [FakePart] = []

    static func window(_ title: String, isModal: Bool = false, _ parts: [FakePart] = []) -> Self {
        Self(role: "AXWindow", title: title, isModal: isModal, parts: parts)
    }

    static func sheet(_ parts: [FakePart]) -> Self {
        Self(role: "AXSheet", parts: parts)
    }

    static func text(_ text: String) -> Self {
        Self(role: "AXStaticText", text: text)
    }

    static func button(_ title: String, isEnabled: Bool = true) -> Self {
        Self(role: "AXButton", title: title, isEnabled: isEnabled)
    }

    static func box(_ title: String, _ number: Double) -> Self {
        Self(role: "AXCheckBox", title: title, number: number)
    }

    static func bar(_ number: Double?, of maximum: Double = 100) -> Self {
        Self(role: "AXProgressIndicator", number: number, maximum: number == nil ? nil : maximum)
    }
}

final class FakeWindows: AccessibilityPort {
    struct State {
        var parts: [AccessibilityElement: WindowPart] = [:]
        var windows: [AccessibilityElement] = []
        var focused: AccessibilityElement?
        var main: AccessibilityElement?
        var otherSpace: Set<AccessibilityElement> = []
        var isRunning = true
        var failure: AccessibilityFailure?
        var pressFailure: AccessibilityFailure?
        var pressed: [String] = []
        var broughtToFront: [String] = []
        var nextID: Int32 = 200_000
        var readDuration = Duration.zero
        var failureAfterPress: AccessibilityFailure?
        var now = ContinuousClock.now
    }

    static let processID: Int32 = 43
    let state = Mutex(State())

    init(_ windows: [FakePart]) {
        show(windows)
    }

    var now: ContinuousClock.Instant {
        state.withLock { $0.now }
    }

    var pressed: [String] {
        state.withLock { $0.pressed }
    }

    func show(_ windows: [FakePart]) {
        state.withLock { state in
            state.parts = [:]
            state.windows = windows.map { Self.add($0, to: &state) }
        }
    }

    func changeFirst(_ windows: [FakePart]) {
        state.withLock { state in
            guard let first = state.windows.first, let changed = windows.first else {
                return
            }
            let children = changed.parts.map { Self.add($0, to: &state) }
            state.parts[first]?.title = changed.title
            state.parts[first]?.children = children
            state.windows = [first] + windows.dropFirst().map { Self.add($0, to: &state) }
        }
    }

    func edit(_ role: String, _ change: (inout WindowPart) -> Void) {
        state.withLock { state in
            for (element, part) in state.parts where part.role == role {
                var next = part
                change(&next)
                state.parts[element] = next
            }
        }
    }

    func focus(_ isFocused: (WindowPart) -> Bool) {
        state.withLock { state in
            state.focused = state.parts.first { isFocused($0.value) }?.key
        }
    }

    func makeMain(_ isMain: (WindowPart) -> Bool) {
        state.withLock { state in
            state.main = state.parts.first { isMain($0.value) }?.key
        }
    }

    func moveToAnotherSpace(_ isMoved: Bool) {
        state.withLock { $0.otherSpace = isMoved ? Set($0.windows) : [] }
    }

    func removeWindow() {
        state.withLock { state in
            state.windows.first.map { state.parts[$0] = nil }
            state.windows = Array(state.windows.dropFirst())
        }
    }

    func isRunning(_: Int32) -> Bool {
        state.withLock { $0.isRunning }
    }

    func focusedWindow(of _: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        try check()
        return state.withLock { $0.focused ?? $0.windows.first }
    }

    func mainWindow(of _: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        try check()
        return state.withLock { $0.main ?? $0.windows.first }
    }

    func windows(of _: Int32) throws(AccessibilityFailure) -> [AccessibilityElement] {
        try check()
        return state.withLock { state in state.windows.filter { !state.otherSpace.contains($0) } }
    }

    func parent(of element: AccessibilityElement) throws(AccessibilityFailure) -> AccessibilityElement? {
        try check()
        return state.withLock { state in state.parts.first { $0.value.children.contains(element) }?.key }
    }

    func windowPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> WindowPart {
        try check()
        let part = state.withLock {
            $0.now += $0.readDuration
            return $0.parts[element]
        }
        guard let part else {
            throw .gone
        }
        return part
    }

    func bringToFront(_ window: AccessibilityElement, of _: Int32) throws(AccessibilityFailure) {
        state.withLock { $0.broughtToFront.append($0.parts[window]?.title ?? "") }
    }

    func press(_ element: AccessibilityElement) throws(AccessibilityFailure) {
        let failure = state.withLock {
            $0.pressed.append($0.parts[element]?.title ?? "")
            $0.failure = $0.failureAfterPress ?? $0.failure
            return $0.pressFailure
        }
        if let failure {
            throw failure
        }
    }

    func menuBar(of _: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        nil
    }

    func menuNode(_: AccessibilityElement) throws(AccessibilityFailure) -> MenuNode {
        throw .gone
    }

    func isFrontmost(_: Int32) throws(AccessibilityFailure) -> Bool {
        true
    }

    private func check() throws(AccessibilityFailure) {
        if let failure = state.withLock({ $0.failure }) {
            throw failure
        }
    }

    private static func add(_ part: FakePart, to state: inout State) -> AccessibilityElement {
        let children = part.parts.map { add($0, to: &state) }
        state.nextID += 1
        let element = AccessibilityElement(AXUIElementCreateApplication(state.nextID))
        state.parts[element] = WindowPart(
            element: element,
            role: part.role,
            subrole: part.subrole,
            title: part.title,
            text: part.text,
            number: part.number,
            minimum: part.number == nil ? nil : 0,
            maximum: part.maximum,
            isEnabled: part.isEnabled,
            isModal: part.isModal,
            children: children
        )
        return element
    }
}
