#if os(macOS)
    import Foundation

    final class StandInProcess {
        private let process = Process()
        private let input = Pipe()
        private var lines: AsyncLineSequence<FileHandle.AsyncBytes>.AsyncIterator

        init?(programURL: URL) {
            let output = Pipe()
            process.executableURL = programURL
            process.arguments = ["stand-in-host"]
            process.standardInput = input
            process.standardOutput = output
            lines = output.fileHandleForReading.bytes.lines.makeAsyncIterator()
            guard (try? process.run()) != nil else {
                return nil
            }
        }

        func send(_ command: StandInCommand) {
            try? input.fileHandleForWriting.write(contentsOf: Data("\(command.line)\n".utf8))
        }

        func obeys(_ command: StandInCommand) async -> Bool {
            send(command)
            return await (try? lines.next()) == StandInHost.doneLine
        }

        func signal(_ number: Int32) {
            kill(process.processIdentifier, number)
        }

        func killHelper() {
            let search = Process()
            search.executableURL = URL(filePath: "/usr/bin/pkill")
            search.arguments = ["-KILL", "-P", String(process.processIdentifier), "-f", "only-this-display"]
            guard (try? search.run()) != nil else {
                return
            }
            search.waitUntilExit()
        }

        func end(_ action: () -> Void) async {
            guard process.isRunning else {
                return
            }
            action()
            process.waitUntilExit()
        }
    }
#endif
