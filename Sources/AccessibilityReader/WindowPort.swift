import CoreGraphics
import Foundation

public enum WindowFailure: Error, Equatable, Sendable {
    case notAllowed
    case noAnswer
    case gone
    case refused
}

public struct WindowSighting: Equatable, Sendable {
    public let windowID: UInt32
    public let processID: Int32
    public let title: String
    public let frame: CGRect

    public init(windowID: UInt32, processID: Int32, title: String, frame: CGRect) {
        self.windowID = windowID
        self.processID = processID
        self.title = title
        self.frame = frame
    }
}

public struct WindowState: Equatable, Sendable {
    let element: AccessibilityElement
    var title = ""
    var frame: CGRect
    var canMove = true
    var canResize = true
    var isFullScreen = false
    var isSheet = false
}

public struct DisplayArea: Equatable, Sendable {
    public let displayID: UInt32
    public let uuid: UUID
    public let frame: CGRect
    public let visible: CGRect

    public init(displayID: UInt32, uuid: UUID, frame: CGRect, visible: CGRect) {
        self.displayID = displayID
        self.uuid = uuid
        self.frame = frame
        self.visible = visible
    }
}

public protocol WindowPort: Sendable {
    var now: ContinuousClock.Instant { get }
    func sightings() -> [WindowSighting]
    func windows(of processID: Int32) throws(WindowFailure) -> [WindowState]
    func window(at point: CGPoint, of processID: Int32) throws(WindowFailure) -> AccessibilityElement?
    func state(of element: AccessibilityElement) throws(WindowFailure) -> WindowState
    func setSize(_ size: CGSize, of element: AccessibilityElement) throws(WindowFailure)
    func setPosition(_ point: CGPoint, of element: AccessibilityElement) throws(WindowFailure)
    func isEnhanced(_ processID: Int32) throws(WindowFailure) -> Bool
    func setEnhanced(_ isOn: Bool, of processID: Int32) throws(WindowFailure)
    func raise(_ element: AccessibilityElement, of processID: Int32) throws(WindowFailure)
    func pause(for duration: Duration) async
}
