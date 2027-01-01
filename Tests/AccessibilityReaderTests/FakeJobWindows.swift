import ApplicationServices
import CoreGraphics
import CoreProtocol
import Synchronization
@testable import AccessibilityReader

struct FakePart: Sendable {
    var role: String
    var title = ""
    var description = ""
    var text: String?
    var number: Double?
    var maximum: Double?
    var isEnabled = true
    var isModal = false
    var subrole: String?
    var identifier: String?
    var axHelp = ""
    var frame: CGRect?
    var parts: [FakePart] = []

    func placed(x: CGFloat, y: CGFloat) -> Self {
        var copy = self
        copy.frame = CGRect(x: x, y: y, width: 80, height: 20)
        return copy
    }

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

final class FakeJobWindows: AccessibilityPort {
    struct State {
        var parts: [AccessibilityElement: WindowPart] = [:]
        var windows: [AccessibilityElement] = []
        var focused: AccessibilityElement?
        var main: AccessibilityElement?
        var otherSpace: Set<AccessibilityElement> = []
        var isRunning = true
        var failure: AccessibilityFailure?
        var pressFailure: AccessibilityFailure?
        var frames: [AccessibilityElement: CGRect] = [:]
        var elementPIDs: [AccessibilityElement: Int32] = [:]
        var identifiers: [AccessibilityElement: String] = [:]
        var descriptions: [AccessibilityElement: String] = [:]
        var axHelps: [AccessibilityElement: String] = [:]
        var parents: [AccessibilityElement: AccessibilityElement] = [:]
        var cover: AccessibilityElement?
        var link: URL?
        var loaded: Bool?
        var pageAccess: PageAccess?
        var help: String?
        var helpReads = 0
        var scrolls: [Double] = []
        var typed: [String] = []
        var fieldStates: [AccessibilityElement: FieldEditState] = [:]
        var acceptsText = true
        var rolesOfReadTexts: [String] = []
        var beforeScreenPart: (@Sendable () -> Void)?
        var beforeWindowPart: (@Sendable () -> Void)?
        var afterPress: (@Sendable () -> Void)?
        var pressed: [String] = []
        var broughtToFront: [String] = []
        var focusOnRaise = false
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

    func pause(for duration: Duration) async throws {
        try await Task.sleep(for: duration / 50)
    }

    func processID(of element: AccessibilityElement) -> Int32? {
        state.withLock { $0.elementPIDs[element] ?? Self.processID }
    }

    func pageAccess(in _: FrontApp) -> PageAccess? {
        state.withLock { $0.pageAccess }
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

    func open(_ window: FakePart) {
        state.withLock { state in
            let opened = Self.add(window, to: &state)
            state.windows.insert(opened, at: 0)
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
        return state.withLock { $0.parents[element] }
    }

    func windowPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> WindowPart {
        try check()
        state.withLock { $0.beforeWindowPart }?()
        let part = state.withLock {
            $0.now += $0.readDuration
            return $0.parts[element]
        }
        guard var part else {
            throw .gone
        }
        part.text = nil
        return part
    }

    func text(of element: AccessibilityElement) throws(AccessibilityFailure) -> String? {
        try check()
        return state.withLock { state in
            let part = state.parts[element]
            state.now += state.readDuration
            state.rolesOfReadTexts.append(part?.role ?? "")
            return part?.text
        }
    }

    func screenPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> ScreenPart {
        state.withLock { $0.beforeScreenPart }?()
        let part = try windowPart(element)
        return ScreenPart(
            element: element,
            role: part.role,
            subrole: part.subrole,
            identifier: state.withLock { $0.identifiers[element] },
            title: part.title,
            help: state.withLock { $0.descriptions[element] ?? "" },
            axHelp: state.withLock { $0.axHelps[element] ?? "" },
            number: part.number,
            isEnabled: part.isEnabled,
            frame: state.withLock { $0.frames[element] },
            children: part.children
        )
    }

    func element(at point: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement? {
        state.withLock { state in
            state.cover ?? state.frames
                .first { $0.value.contains(point) && state.parts[$0.key]?.children.isEmpty == true }?.key
        }
    }

    func helpText(_: AccessibilityElement) throws(AccessibilityFailure) -> String? {
        state.withLock { state in
            state.helpReads += 1
            return state.help
        }
    }

    func pageLoaded(_: AccessibilityElement) throws(AccessibilityFailure) -> Bool? {
        state.withLock { $0.loaded }
    }

    func linkDestination(_: AccessibilityElement) throws(AccessibilityFailure) -> URL? {
        state.withLock { $0.link }
    }

    func moveScrollBar(_ element: AccessibilityElement, to fraction: Double) throws(AccessibilityFailure) {
        try check()
        state.withLock {
            $0.parts[element]?.number = fraction
            $0.scrolls.append(fraction)
        }
    }

    func insertAtEnd(
        _ text: String,
        to element: AccessibilityElement
    ) throws(AccessibilityFailure) -> (before: Int, after: Int?) {
        guard state.withLock({ $0.acceptsText }) else { return (9, 9) }
        return state.withLock { state in
            state.typed.append("\(state.parts[element]?.title ?? ""): \(text)")
            let before = state.fieldStates[element]?.characters ?? 9
            let after = before + text.utf16.count
            state.fieldStates[element] = FieldEditState(isFocused: true, characters: after, caret: after)
            return (before, after)
        }
    }

    func fieldEditState(of element: AccessibilityElement) throws(AccessibilityFailure) -> FieldEditState? {
        try check()
        return state.withLock { $0.fieldStates[element] }
    }

    func cover(with isCover: (WindowPart) -> Bool) {
        state.withLock { state in
            state.cover = state.parts.first { isCover($0.value) }?.key
        }
    }

    func cover() {
        state.withLock { state in
            state.cover = Self.add(.window("Another app"), to: &state)
        }
    }

    func bringToFront(_ window: AccessibilityElement, of _: Int32) throws(AccessibilityFailure) {
        state.withLock {
            $0.broughtToFront.append($0.parts[window]?.title ?? "")
            if $0.focusOnRaise { $0.focused = window }
        }
    }

    func press(_ element: AccessibilityElement) throws(AccessibilityFailure) {
        let failure = state.withLock {
            $0.pressed.append($0.parts[element]?.title ?? "")
            $0.failure = $0.failureAfterPress ?? $0.failure
            return $0.pressFailure
        }
        state.withLock { $0.afterPress }?()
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

    static func add(_ part: FakePart, to state: inout State) -> AccessibilityElement {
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
        let ownPlace = CGFloat(state.nextID - 200_000) * 30
        state.frames[element] = part.frame ?? CGRect(x: 100, y: ownPlace, width: 80, height: 20)
        if let identifier = part.identifier { state.identifiers[element] = identifier }
        if !part.description.isEmpty { state.descriptions[element] = part.description }
        if !part.axHelp.isEmpty { state.axHelps[element] = part.axHelp }
        children.forEach { state.parents[$0] = element }
        return element
    }
}
