#if os(macOS)
    import Synchronization

    public final class HiddenProcess: Sendable {
        private let current = Mutex<Int32?>(nil)

        public init() {}

        public var processID: Int32? {
            current.withLock { $0 }
        }

        public func contains(_ processID: Int32?) -> Bool {
            processID != nil && processID == self.processID
        }

        func set(_ processID: Int32?) {
            current.withLock { $0 = processID }
        }
    }
#endif
