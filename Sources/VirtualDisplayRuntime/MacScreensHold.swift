#if os(macOS)
    import Foundation

    public protocol MacScreensHolding: Sendable {
        func hold(on displayID: UInt32, onEnd: @escaping @Sendable () async -> Void) async -> Bool
        func letGo(of displayID: UInt32) async
    }

    public actor HelperMacScreensHold: MacScreensHolding {
        private struct Helper {
            let id: UUID
            let input: FileHandle
            let exit: Task<Void, Never>
        }

        private let executableURL: URL
        private let arguments: @Sendable (UInt32) -> [String]
        private let startLimit: Duration
        private let returnLimit: Duration
        private var helpers: [UInt32: Helper] = [:]

        public init(
            executableURL: URL,
            arguments: @escaping @Sendable (UInt32) -> [String] = OnlyThisDisplayHelper.arguments(for:),
            startLimit: Duration = .seconds(3),
            returnLimit: Duration = .milliseconds(300)
        ) {
            self.executableURL = executableURL
            self.arguments = arguments
            self.startLimit = startLimit
            self.returnLimit = returnLimit
        }

        public func hold(on displayID: UInt32, onEnd: @escaping @Sendable () async -> Void) async -> Bool {
            guard helpers[displayID] == nil, let (helper, output) = start(displayID) else {
                return false
            }
            helpers[displayID] = helper
            let firstLine = Task {
                var lines = output.bytes.lines.makeAsyncIterator()
                return try? await lines.next()
            }
            let line = await TeardownDeadline.wait(
                for: firstLine,
                until: .now + startLimit,
                cancelOnTimeout: true
            )
            guard helpers[displayID]?.id == helper.id else {
                return false
            }
            guard line == OnlyThisDisplayHelper.readyLine else {
                await letGo(of: displayID)
                return false
            }
            Task {
                await helper.exit.value
                await helperDidEnd(helper.id, displayID: displayID, onEnd: onEnd)
            }
            return true
        }

        public func letGo(of displayID: UInt32) async {
            guard let helper = helpers.removeValue(forKey: displayID) else {
                return
            }
            try? helper.input.close()
            await TeardownDeadline.wait(for: helper.exit, until: .now + returnLimit)
        }

        private func helperDidEnd(_ id: UUID, displayID: UInt32, onEnd: @Sendable () async -> Void) async {
            guard helpers[displayID]?.id == id else {
                return
            }
            helpers[displayID] = nil
            await onEnd()
        }

        private func start(_ displayID: UInt32) -> (Helper, FileHandle)? {
            let (process, input, output) = (Process(), Pipe(), Pipe())
            process.executableURL = executableURL
            process.arguments = arguments(displayID)
            process.standardInput = input
            process.standardOutput = output
            let (exits, continuation) = AsyncStream<Void>.makeStream()
            process.terminationHandler = { _ in continuation.finish() }
            let writeEnd = input.fileHandleForWriting
            guard fcntl(writeEnd.fileDescriptor, F_SETFD, FD_CLOEXEC) == 0, (try? process.run()) != nil else {
                return nil
            }
            let exit = Task {
                for await _ in exits {}
            }
            return (Helper(id: UUID(), input: writeEnd, exit: exit), output.fileHandleForReading)
        }
    }
#endif
