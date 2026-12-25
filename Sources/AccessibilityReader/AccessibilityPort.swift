import ApplicationServices
import CoreProtocol

public struct FrontApp: Equatable, Sendable {
    public let processID: Int32
    public let app: MenuApp
    public let opensWebPages: Bool

    public init(processID: Int32, app: MenuApp, opensWebPages: Bool) {
        self.processID = processID
        self.app = app
        self.opensWebPages = opensWebPages
    }
}

public struct AccessibilityElement: Hashable, @unchecked Sendable {
    let reference: AXUIElement

    init(_ reference: AXUIElement) {
        self.reference = reference
    }
}

public struct RawMenuShortcut: Equatable, Sendable {
    var character: String?
    var glyph: Int?
    var modifiers = 0
}

public struct MenuNode: Equatable, Sendable {
    let element: AccessibilityElement
    var title = ""
    var isEnabled = true
    var action: String?
    var shortcut = RawMenuShortcut()
    var children: [AccessibilityElement] = []
}

public enum AccessibilityFailure: Error, Equatable, Sendable {
    case notAllowed
    case noAnswer
    case gone
}

public protocol AccessibilityPort: Sendable {
    var now: ContinuousClock.Instant { get }
    func menuBar(of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement?
    func menuNode(_ element: AccessibilityElement) throws(AccessibilityFailure) -> MenuNode
    func isFrontmost(_ processID: Int32) throws(AccessibilityFailure) -> Bool
    func press(_ element: AccessibilityElement) throws(AccessibilityFailure)
}
