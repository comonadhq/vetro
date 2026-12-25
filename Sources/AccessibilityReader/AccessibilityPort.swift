import ApplicationServices
import CoreGraphics
import CoreProtocol
import Foundation

public struct FrontApp: Equatable, Sendable {
    private static let systemFolder = "/System/Library/"
    private static let finder = "com.apple.finder"

    public let processID: Int32
    public let app: MenuApp
    public let opensWebPages: Bool
    let isSystemPrompt: Bool

    public init(processID: Int32, app: MenuApp, opensWebPages: Bool, bundle: URL? = nil) {
        self.processID = processID
        self.app = app
        self.opensWebPages = opensWebPages
        isSystemPrompt = app.bundleID.value != Self.finder
            && bundle?.path(percentEncoded: false).hasPrefix(Self.systemFolder) == true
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
    func isRunning(_ processID: Int32) -> Bool
    func focusedWindow(of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement?
    func mainWindow(of processID: Int32) throws(AccessibilityFailure) -> AccessibilityElement?
    func windows(of processID: Int32) throws(AccessibilityFailure) -> [AccessibilityElement]
    func parent(of element: AccessibilityElement) throws(AccessibilityFailure) -> AccessibilityElement?
    func windowPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> WindowPart
    func text(of element: AccessibilityElement) throws(AccessibilityFailure) -> String?
    func screenPart(_ element: AccessibilityElement) throws(AccessibilityFailure) -> ScreenPart
    func element(at point: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement?
    func insert(_ text: String, into element: AccessibilityElement) throws(AccessibilityFailure)
    func bringToFront(_ window: AccessibilityElement, of processID: Int32) throws(AccessibilityFailure)
    func press(_ element: AccessibilityElement) throws(AccessibilityFailure)
}
