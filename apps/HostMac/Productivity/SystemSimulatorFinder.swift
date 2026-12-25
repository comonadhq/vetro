import AccessibilityReader
import AppKit
import CoreProtocol
import InputEngine
import Synchronization

struct RunningAppID: Equatable, Sendable {
    let processID: pid_t
    let launchDate: Date?
}

final class RunningAppVersion: Sendable {
    private let last = Mutex<(app: RunningAppID, version: String?)?>(nil)

    func version(of app: RunningAppID, at bundle: URL) -> String? {
        if let known = last.withLock({ $0 }), known.app == app {
            return known.version
        }
        let info = NSDictionary(contentsOf: bundle.appending(path: "Contents/Info.plist"))
        let version = info?["CFBundleShortVersionString"] as? String
        last.withLock { $0 = (app, version) }
        return version
    }
}

final class SystemSimulatorFinder: SimulatorFinding {
    private let versions = RunningAppVersion()
    private let screens = SimulatedScreen()
    private let hasSeenScreen = Mutex(false)

    func inFront() -> SimulatorInFront {
        let front = NSWorkspace.shared.frontmostApplication
        let version = front.flatMap { front in
            front.bundleURL.flatMap { bundle in
                let app = RunningAppID(processID: front.processIdentifier, launchDate: front.launchDate)
                return versions.version(of: app, at: bundle)
            }
        }
        return SimulatorInFront(bundleID: front?.bundleIdentifier, version: version)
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
}
