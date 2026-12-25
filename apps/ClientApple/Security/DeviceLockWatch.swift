import Foundation
import Synchronization
import UIKit

struct DeviceLockWatch: Sendable {
    struct Run<Value: Sendable>: Sendable {
        let value: Value
        let deviceLocked: Bool
    }

    private struct State {
        var deviceLocked = false
        var cancel: (@Sendable () -> Void)?
    }

    var center: NotificationCenter = .default

    func run<Value: Sendable>(_ operation: @escaping @Sendable () async -> Value) async -> Run<Value> {
        let state = Mutex(State())
        let observer = center.addObserver(
            forName: UIApplication.protectedDataWillBecomeUnavailableNotification,
            object: nil,
            queue: nil
        ) { _ in
            let cancel = state.withLock { current -> (@Sendable () -> Void)? in
                current.deviceLocked = true
                return current.cancel
            }
            cancel?()
        }
        defer { center.removeObserver(observer) }
        let task = Task { await operation() }
        let lockedBeforeStart = state.withLock { current -> Bool in
            current.cancel = { task.cancel() }
            return current.deviceLocked
        }
        if lockedBeforeStart {
            task.cancel()
        }
        let value = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        return Run(value: value, deviceLocked: state.withLock(\.deviceLocked))
    }
}
