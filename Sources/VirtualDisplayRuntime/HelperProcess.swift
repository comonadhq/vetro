#if os(macOS)
    import Foundation

    struct HelperProcess: Sendable {
        let id = UUID()
        let processID: Int32
        let input: FileHandle
        let exit: Task<Void, Never>
        private let output: FileHandle

        init?(_ executableURL: URL, arguments: [String]) {
            let (process, input, output) = (Process(), Pipe(), Pipe())
            process.executableURL = executableURL
            process.arguments = arguments
            process.standardInput = input
            process.standardOutput = output
            let (exits, continuation) = AsyncStream<Void>.makeStream()
            process.terminationHandler = { _ in continuation.finish() }
            let writeEnd = input.fileHandleForWriting
            guard fcntl(writeEnd.fileDescriptor, F_SETFD, FD_CLOEXEC) == 0,
                  fcntl(writeEnd.fileDescriptor, F_SETNOSIGPIPE, 1) == 0,
                  (try? process.run()) != nil
            else {
                return nil
            }
            processID = process.processIdentifier
            self.input = writeEnd
            self.output = output.fileHandleForReading
            exit = Task {
                for await _ in exits {}
            }
        }

        func firstLine(within limit: Duration) async -> String? {
            let line = Task { [output] in
                var lines = output.bytes.lines.makeAsyncIterator()
                return try? await lines.next()
            }
            return await TeardownDeadline.wait(for: line, until: .now + limit, cancelOnTimeout: true).flatMap(\.self)
        }
    }
#endif
