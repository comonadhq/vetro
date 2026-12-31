import ApplicationServices
import CoreProtocol
import Dispatch
import Synchronization
@testable import AccessibilityReader

struct FakeItem: Sendable {
    var title: String
    var action: String?
    var isEnabled = true
    var shortcut = RawMenuShortcut()
    var items: [FakeItem] = []

    init(
        _ title: String,
        action: String? = nil,
        isEnabled: Bool = true,
        key: String? = nil,
        items: [FakeItem] = []
    ) {
        self.title = title
        self.action = action
        self.isEnabled = isEnabled
        shortcut = RawMenuShortcut(character: key)
        self.items = items
    }
}

final class FakeMenus: AccessibilityPort {
    struct State {
        var nodes: [AccessibilityElement: MenuNode] = [:]
        var pressed: [String] = []
        var now = ContinuousClock.now
        var barFailure: AccessibilityFailure?
        var pressFailure: AccessibilityFailure?
        var isFrontmost = true
        var silentTitles: Set<String> = []
        var readDuration = Duration.zero
        var nextID: Int32 = 100_000
        var queues: Set<String> = []
        var focusedWindow: AccessibilityElement?
        var focusedWindowFailure: AccessibilityFailure?
        var fieldStates: [AccessibilityElement: FieldEditState] = [:]
        var onRead: (@Sendable () -> Void)?
    }

    static let processID: Int32 = 42
    let state = Mutex(State())
    private let bar: AccessibilityElement

    init(_ menus: [FakeItem]) {
        var built = State()
        bar = Self.add(FakeItem("", items: [FakeItem("Apple", items: [FakeItem("Lock Screen")])] + menus), to: &built)
        state.withLock { $0 = built }
    }

    var now: ContinuousClock.Instant {
        state.withLock { $0.now }
    }

    var pressed: [String] {
        state.withLock { $0.pressed }
    }

    func processID(of _: AccessibilityElement) -> Int32? {
        Self.processID
    }

    func menuBar(of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        if let failure = state.withLock({ $0.barFailure }) {
            throw failure
        }
        return processID == Self.processID ? bar : nil
    }

    func menuNode(_ element: AccessibilityElement) throws(AccessibilityFailure) -> MenuNode {
        let queue = String(cString: __dispatch_queue_get_label(nil))
        let (node, onRead) = state.withLock {
            $0.queues.insert(queue)
            $0.now += $0.readDuration
            return ($0.nodes[element], $0.onRead)
        }
        onRead?()
        guard let node else {
            throw .gone
        }
        if state.withLock({ $0.silentTitles.contains(node.title) }) {
            throw .noAnswer
        }
        return node
    }

    func isFrontmost(_: Int32) throws(AccessibilityFailure) -> Bool {
        state.withLock { $0.isFrontmost }
    }

    func isRunning(_: Int32) -> Bool {
        true
    }

    func focusedWindow(of _: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        if let failure = state.withLock({ $0.focusedWindowFailure }) {
            throw failure
        }
        return state.withLock { $0.focusedWindow }
    }

    func mainWindow(of _: Int32) throws(AccessibilityFailure) -> AccessibilityElement? {
        nil
    }

    func windows(of _: Int32) throws(AccessibilityFailure) -> [AccessibilityElement] {
        []
    }

    func parent(of _: AccessibilityElement) throws(AccessibilityFailure) -> AccessibilityElement? {
        nil
    }

    func windowPart(_: AccessibilityElement) throws(AccessibilityFailure) -> WindowPart {
        throw .gone
    }

    func text(of _: AccessibilityElement) throws(AccessibilityFailure) -> String? {
        nil
    }

    func screenPart(_: AccessibilityElement) throws(AccessibilityFailure) -> ScreenPart {
        throw .gone
    }

    func element(at _: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement? {
        nil
    }

    func fieldEditState(of element: AccessibilityElement) throws(AccessibilityFailure) -> FieldEditState? {
        state.withLock { $0.fieldStates[element] }
    }

    func insertAtEnd(_: String, to _: AccessibilityElement) throws(AccessibilityFailure) -> (before: Int, after: Int?) {
        throw .gone
    }

    func bringToFront(_: AccessibilityElement, of _: Int32) throws(AccessibilityFailure) {
        throw .gone
    }

    func press(_ element: AccessibilityElement) throws(AccessibilityFailure) {
        let failure = state.withLock {
            $0.pressed.append($0.nodes[element]?.title ?? "")
            return $0.pressFailure
        }
        if let failure {
            throw failure
        }
    }

    func change(_ title: String, _ edit: (inout MenuNode) -> Void) {
        state.withLock { state in
            for (element, node) in state.nodes where node.title == title {
                var changed = node
                edit(&changed)
                state.nodes[element] = changed
            }
        }
    }

    func remove(_ title: String) {
        state.withLock { state in
            state.nodes = state.nodes.filter { $0.value.title != title }
        }
    }

    private static func add(_ item: FakeItem, to state: inout State) -> AccessibilityElement {
        let children: [AccessibilityElement] = if item.items.isEmpty {
            []
        } else if item.title.isEmpty {
            item.items.map { add($0, to: &state) }
        } else {
            [add(FakeItem("", items: item.items), to: &state)]
        }
        state.nextID += 1
        let element = AccessibilityElement(AXUIElementCreateApplication(state.nextID))
        state.nodes[element] = MenuNode(
            element: element,
            title: item.title,
            isEnabled: item.isEnabled,
            action: item.action,
            shortcut: item.shortcut,
            children: children
        )
        return element
    }
}
