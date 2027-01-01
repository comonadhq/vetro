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

    public var canAsk: Bool {
        !isSystemPrompt && !ProtectedApps.isNeverAsked(app.bundleID.value)
    }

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

    public var processID: Int32? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(reference, &pid) == .success, pid > 0 else {
            return nil
        }
        return pid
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

public struct FieldEditState: Equatable, Sendable {
    public let isFocused: Bool
    public let characters: Int
    public let caret: Int?

    public init(isFocused: Bool, characters: Int, caret: Int?) {
        self.isFocused = isFocused
        self.characters = characters
        self.caret = caret
    }
}

public enum SelectedFilesResult: Equatable, Sendable {
    case files([URL])
    case tooMany
}

public protocol AccessibilityPort: Sendable {
    var now: ContinuousClock.Instant { get }
    func pause(for duration: Duration) async throws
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
    func helpText(_ element: AccessibilityElement) throws(AccessibilityFailure) -> String?
    func element(at point: CGPoint) throws(AccessibilityFailure) -> AccessibilityElement?
    func processID(of element: AccessibilityElement) -> Int32?
    func insertAtEnd(_ text: String, to element: AccessibilityElement) throws(AccessibilityFailure)
        -> (before: Int, after: Int?)
    func fieldEditState(of element: AccessibilityElement) throws(AccessibilityFailure) -> FieldEditState?
    func bringToFront(_ window: AccessibilityElement, of processID: Int32) throws(AccessibilityFailure)
    func pageLoaded(_ element: AccessibilityElement) throws(AccessibilityFailure) -> Bool?
    func pageAccess(in front: FrontApp) -> PageAccess?
    func linkDestination(_ element: AccessibilityElement) throws(AccessibilityFailure) -> URL?
    func selectedFileURLs(in processID: Int32) throws(AccessibilityFailure) -> SelectedFilesResult
    func moveScrollBar(_ element: AccessibilityElement, to fraction: Double) throws(AccessibilityFailure)
    func press(_ element: AccessibilityElement) throws(AccessibilityFailure)
}

public extension AccessibilityPort {
    func pause(for duration: Duration) async throws { try await Task.sleep(for: duration) }
    func processID(of element: AccessibilityElement) -> Int32? { element.processID }
    func pageAccess(in _: FrontApp) -> PageAccess? { nil }
    func helpText(_: AccessibilityElement) throws(AccessibilityFailure) -> String? { nil }
    func fieldEditState(of _: AccessibilityElement) throws(AccessibilityFailure) -> FieldEditState? { nil }
    func pageLoaded(_: AccessibilityElement) throws(AccessibilityFailure) -> Bool? { nil }
    func linkDestination(_: AccessibilityElement) throws(AccessibilityFailure) -> URL? { nil }
    func selectedFileURLs(in _: Int32) throws(AccessibilityFailure) -> SelectedFilesResult { .files([]) }
    func moveScrollBar(_: AccessibilityElement, to _: Double) throws(AccessibilityFailure) { throw .gone }
}

extension AccessibilityPort {
    func append(_ text: String, to element: AccessibilityElement) throws(AccessibilityFailure) {
        let counts = try insertAtEnd(text, to: element)
        let (expected, overflow) = counts.before.addingReportingOverflow(text.utf16.count)
        guard counts.before >= 0, !overflow, counts.after == expected else { throw .noAnswer }
    }
}
