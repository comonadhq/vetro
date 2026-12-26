import ApplicationServices
import CoreProtocol

public struct SwitchableApp: Equatable, Sendable {
    public let processID: Int32
    public let bundleID: String
    public let hasWindow: Bool

    public init(processID: Int32, bundleID: String, hasWindow: Bool) {
        self.processID = processID
        self.bundleID = bundleID
        self.hasWindow = hasWindow
    }
}

public enum NextApp {
    public static let finder = "com.apple.finder"
    private static let longestAnswer: Float = 1

    public static func choice(after front: Int32?, among apps: [SwitchableApp]) -> SwitchableApp? {
        let others = apps.filter { $0.processID != front && !ProtectedApps.isNeverAsked($0.bundleID) }
        return others.first(where: \.hasWindow) ?? others.first { $0.bundleID == finder }
    }

    public static func bringToFront(_ processID: Int32) -> Bool {
        let app = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(app, longestAnswer)
        return AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue) == .success
    }
}
