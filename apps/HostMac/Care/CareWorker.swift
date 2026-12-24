import Darwin
import Foundation

enum CareWorker {
    private static let queue = DispatchQueue(
        label: "uk.co.comonad.vetro.host.care-files",
        qos: .utility,
        attributes: .concurrent
    )

    static func steps<Step: Sendable>(
        within limit: Duration? = nil,
        _ body: @escaping @Sendable (_ report: @Sendable (Step) -> Void) -> Void
    ) -> AsyncStream<Step> {
        AsyncStream { continuation in
            queue.async {
                withoutCloudDownloads { body { continuation.yield($0) } }
                continuation.finish()
            }
            if let limit {
                let watchdog = Task {
                    try await Task.sleep(for: limit)
                    continuation.finish()
                }
                continuation.onTermination = { _ in watchdog.cancel() }
            }
        }
    }

    static func withoutCloudDownloads<Value>(_ body: () -> Value) -> Value {
        let type = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
        let previous = getiopolicy_np(type, IOPOL_SCOPE_THREAD)
        _ = setiopolicy_np(type, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { _ = setiopolicy_np(type, IOPOL_SCOPE_THREAD, previous) }
        return body()
    }
}
