import Synchronization

final class StopMark: Sendable {
    private let mark = Mutex(false)

    var isSet: Bool {
        mark.withLock { $0 }
    }

    func set() {
        mark.withLock { $0 = true }
    }
}
