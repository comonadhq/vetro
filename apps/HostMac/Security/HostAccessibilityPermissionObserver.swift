import Foundation
import Synchronization

@MainActor
protocol AccessibilityPermissionObserving: AnyObject {
    func startObserving(onChange: @escaping @MainActor () -> Void)
    func stopObserving()
}

private final class AccessibilityObserverTokenBox: @unchecked Sendable {
    private let center: NotificationCenter
    private let lock = Mutex(())
    private var token: NSObjectProtocol?

    init(center: NotificationCenter) {
        self.center = center
    }

    func replace(with newToken: NSObjectProtocol?) {
        let previous: NSObjectProtocol? = lock.withLock { _ in
            let old = token
            token = newToken
            return old
        }
        if let previous {
            center.removeObserver(previous)
        }
    }

    deinit {
        replace(with: nil)
    }
}

@MainActor
final class SystemAccessibilityPermissionObserver: AccessibilityPermissionObserving {
    static let accessibilityNotificationName = NSNotification.Name("com.apple.accessibility.api")

    private let notificationCenter: NotificationCenter
    private let observerBox: AccessibilityObserverTokenBox

    init(notificationCenter: NotificationCenter = DistributedNotificationCenter.default()) {
        self.notificationCenter = notificationCenter
        observerBox = AccessibilityObserverTokenBox(center: notificationCenter)
    }

    func startObserving(onChange: @escaping @MainActor () -> Void) {
        let newToken = notificationCenter.addObserver(
            forName: Self.accessibilityNotificationName,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                onChange()
            }
        }
        observerBox.replace(with: newToken)
    }

    func stopObserving() {
        observerBox.replace(with: nil)
    }
}
