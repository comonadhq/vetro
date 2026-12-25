import Foundation

@MainActor
final class SecondProcess: ProbeSecondProcess {
    static let readyWord = "ready"
    static let pressWord = "press"

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    init?(executable: URL, arguments: [String]) async {
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = input
        process.standardOutput = output
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        guard (try? process.run()) != nil else { return nil }
        guard await isReady() else {
            await stop()
            return nil
        }
    }

    func press() async -> Bool {
        let word = Data("\(Self.pressWord)\n".utf8)
        guard (try? input.fileHandleForWriting.write(contentsOf: word)) != nil else { return false }
        for _ in 0 ..< 100 where process.isRunning {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard !process.isRunning else {
            await stop()
            return false
        }
        return process.terminationReason == .uncaughtSignal
    }

    func stop() async {
        process.terminate()
        while process.isRunning {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func isReady() async -> Bool {
        let handle = output.fileHandleForReading
        return await withCheckedContinuation { continuation in
            handle.readabilityHandler = { source in
                source.readabilityHandler = nil
                continuation.resume(returning: !source.availableData.isEmpty)
            }
        }
    }
}
