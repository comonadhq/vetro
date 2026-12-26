import AccessibilityReader
import AppKit
import CapturePipeline
import CoreProtocol
import Foundation
import Synchronization

@MainActor
protocol FrontmostApplicationObserving: AnyObject {
    var frontmostBundleID: String? { get }
    var frontmostProcessID: Int32? { get }
    func frontApp() -> FrontApp?
    func startObserving(onChange: @escaping @MainActor (String?) -> Void)
    func stopObserving()
}

private final class WorkspaceObserverTokenBox: @unchecked Sendable {
    private let lock = Mutex(())
    private var token: NSObjectProtocol?

    func replace(with newToken: NSObjectProtocol?) {
        let previous: NSObjectProtocol? = lock.withLock { _ in
            let old = token
            token = newToken
            return old
        }
        if let previous {
            NSWorkspace.shared.notificationCenter.removeObserver(previous)
        }
    }

    deinit {
        replace(with: nil)
    }
}

@MainActor
final class SystemFrontmostApplicationObserver: FrontmostApplicationObserving {
    private let observerBox = WorkspaceObserverTokenBox()
    private let hiddenProcess: HiddenProcess
    private let readFront: @MainActor () -> NSRunningApplication?

    init(
        hiddenProcess: HiddenProcess = HiddenProcess(),
        readFront: @escaping @MainActor () -> NSRunningApplication? = { NSWorkspace.shared.frontmostApplication }
    ) {
        self.hiddenProcess = hiddenProcess
        self.readFront = readFront
    }

    private var front: NSRunningApplication? {
        readFront().flatMap { hiddenProcess.contains($0.processIdentifier) ? nil : $0 }
    }

    var frontmostBundleID: String? {
        front?.bundleIdentifier
    }

    var frontmostProcessID: Int32? {
        front?.processIdentifier
    }

    func frontApp() -> FrontApp? {
        guard let front,
              front.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              let bundleID = front.bundleIdentifier.flatMap({ try? FrontmostAppBundleID($0) }),
              let app = try? MenuApp(bundleID: bundleID, name: front.localizedName ?? bundleID.value)
        else {
            return nil
        }
        let browsers = URL(string: "https://example.com").map(NSWorkspace.shared.urlsForApplications(toOpen:)) ?? []
        return FrontApp(
            processID: front.processIdentifier,
            app: app,
            opensWebPages: front.bundleURL.map(browsers.contains) ?? false,
            bundle: front.bundleURL
        )
    }

    func startObserving(onChange: @escaping @MainActor (String?) -> Void) {
        let newToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [hiddenProcess] notification in
            let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard !hiddenProcess.contains(activated?.processIdentifier) else {
                return
            }
            let activatedBundle = activated?.bundleIdentifier
            Task { @MainActor in
                let resolved = activatedBundle ?? NSWorkspace.shared.frontmostApplication?.bundleIdentifier
                onChange(resolved)
            }
        }
        observerBox.replace(with: newToken)
    }

    func stopObserving() {
        observerBox.replace(with: nil)
    }
}
