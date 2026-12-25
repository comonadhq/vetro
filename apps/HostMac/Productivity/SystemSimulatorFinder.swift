import AccessibilityReader
import AppKit
import CoreProtocol
import InputEngine
import Synchronization

final class SystemSimulatorFinder: SimulatorFinding {
    private let versions = Mutex<[URL: String]>([:])
    private let screens = SimulatedScreen()
    private let hasSeenScreen = Mutex(false)

    func inFront() -> SimulatorInFront {
        let front = NSWorkspace.shared.frontmostApplication
        return SimulatorInFront(bundleID: front?.bundleIdentifier, version: front?.bundleURL.flatMap(version))
    }

    func screen(at point: GlobalPointerPoint) -> SimulatedScreenAnswer {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let place = try? screens.place(of: point, in: front.processIdentifier)
        else {
            return .noAnswer
        }
        switch place {
        case let .screen(frame):
            hasSeenScreen.withLock { $0 = true }
            return .screen(frame)
        case .otherPart:
            return hasSeenScreen.withLock { $0 } ? .beside : .noAnswer
        case .outside:
            return .beside
        }
    }

    private func version(of app: URL) -> String? {
        if let known = versions.withLock({ $0[app] }) {
            return known
        }
        let found = Bundle(url: app)?.infoDictionary?["CFBundleShortVersionString"] as? String
        versions.withLock { $0[app] = found }
        return found
    }
}
