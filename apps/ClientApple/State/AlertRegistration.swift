import UIKit

@MainActor
final class AlertRegistration {
    static let shared = AlertRegistration { UIApplication.shared.registerForRemoteNotifications() }

    private let timeout: Duration
    private let start: @MainActor () -> Void
    private var registered = false
    private var waiters: [UUID: CheckedContinuation<Bool, Never>] = [:]
    private var timer: Task<Void, Never>?

    init(timeout: Duration = .seconds(10), start: @escaping @MainActor () -> Void) {
        self.timeout = timeout
        self.start = start
    }

    func register() async -> Bool {
        guard !Task.isCancelled else { return false }
        if registered { return true }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiters[id] = continuation
                guard waiters.count == 1 else { return }
                timer = Task { [weak self, timeout] in
                    try? await Task.sleep(for: timeout)
                    if !Task.isCancelled { self?.complete(success: false) }
                }
                start()
            }
        } onCancel: {
            Task { @MainActor in
                self.waiters.removeValue(forKey: id)?.resume(returning: false)
                if self.waiters.isEmpty { self.timer?.cancel() }
            }
        }
    }

    func reset() {
        registered = false
        complete(success: false)
    }

    func complete(success: Bool) {
        guard !waiters.isEmpty else { return }
        registered = success
        timer?.cancel()
        timer = nil
        let pending = waiters
        waiters.removeAll()
        for continuation in pending.values { continuation.resume(returning: success) }
    }
}

extension OrientationDelegate {
    func application(_: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        AlertRegistration.shared.complete(success: !token.isEmpty)
    }

    func application(_: UIApplication, didFailToRegisterForRemoteNotificationsWithError _: any Error) {
        AlertRegistration.shared.reset()
    }
}
