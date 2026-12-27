import AccessibilityReader
import AppKit
import CoreGraphics

@MainActor
struct AppSwitch {
    let openApps: @MainActor () -> [SwitchableApp]
    let bringToFront: @MainActor (Int32) async -> Void

    static let inert = AppSwitch(openApps: { [] }, bringToFront: { _ in })
    static let live = AppSwitch(openApps: liveApps, bringToFront: bringLiveAppToFront)

    private static let smallestSide: CGFloat = 40

    private static func liveApps() -> [SwitchableApp] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        var owners: [Int32] = []
        for window in windows where isShown(window) {
            if let owner = window[kCGWindowOwnerPID as String] as? Int32, !owners.contains(owner) {
                owners.append(owner)
            }
        }
        let shown = owners.compactMap(NSRunningApplication.init(processIdentifier:))
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: NextApp.finder)
            .filter { !owners.contains($0.processIdentifier) }
        return shown.compactMap { app($0, hasWindow: true) } + finder.compactMap { app($0, hasWindow: false) }
    }

    private static func isShown(_ window: [String: Any]) -> Bool {
        guard window[kCGWindowLayer as String] as? Int == 0, window[kCGWindowAlpha as String] as? Double != 0,
              let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds)
        else {
            return false
        }
        return min(frame.width, frame.height) >= smallestSide
    }

    private static func app(_ running: NSRunningApplication, hasWindow: Bool) -> SwitchableApp? {
        guard running.activationPolicy == .regular, let bundleID = running.bundleIdentifier else {
            return nil
        }
        return SwitchableApp(processID: running.processIdentifier, bundleID: bundleID, hasWindow: hasWindow)
    }

    private static func bringLiveAppToFront(_ processID: Int32) async {
        if await !Task.detached(operation: { NextApp.bringToFront(processID) }).value {
            NSRunningApplication(processIdentifier: processID)?.activate()
        }
    }
}

@MainActor
struct HostFieldLeave {
    var appSwitch = AppSwitch.inert
    var timeToClose = Duration.seconds(2)
    var isRunning = false
}
