import AppKit
import Foundation
import Synchronization

@MainActor
protocol FrontmostApplicationObserving: AnyObject {
    var frontmostBundleID: String? { get }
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

    var frontmostBundleID: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    func startObserving(onChange: @escaping @MainActor (String?) -> Void) {
        let newToken = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { notification in
            let activatedBundle = (notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication)?.bundleIdentifier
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
