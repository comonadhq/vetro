import Foundation
import Synchronization

#if os(macOS)
    public final class SystemCloudflaredProcessHandle: CloudflaredProcessHandle, CloudflaredProvisioningProcessHandle {
        static let maxBufferedStderrLines = 256
        static let maxBufferedPartialLineBytes = 16384
        public static let terminationGrace: Duration = .milliseconds(500)

        public let stderrLines: AsyncStream<String>
        public var outputLines: AsyncStream<String> { stderrLines }

        private let stderrContinuation: AsyncStream<String>.Continuation
        private let process: Process
        private let exit: Task<Int32, Never>
        private let grace: Duration
        private let terminatedState = Mutex<Bool>(false)

        static func launch(
            _ request: CloudflaredProcessLaunch,
            readsStandardOutput: Bool,
            grace: Duration = terminationGrace
        ) throws(NetworkAdapterError) -> SystemCloudflaredProcessHandle {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = request.executableURL
            process.arguments = request.arguments
            process.environment = request.environment
            process.standardOutput = readsStandardOutput ? pipe : FileHandle.nullDevice
            process.standardError = pipe
            let (exits, exitContinuation) = AsyncStream<Int32>.makeStream()
            process.terminationHandler = { finished in
                exitContinuation.yield(finished.terminationStatus)
                exitContinuation.finish()
            }
            do {
                try process.run()
            } catch {
                throw .cloudflaredUnavailable("failed to start cloudflared: \(error.localizedDescription)")
            }
            let exit = Task { await exits.first { _ in true } ?? -1 }
            return SystemCloudflaredProcessHandle(process: process, stderrPipe: pipe, exit: exit, grace: grace)
        }

        private init(process: Process, stderrPipe: Pipe, exit: Task<Int32, Never>, grace: Duration) {
            self.process = process
            self.exit = exit
            self.grace = grace
            let (stream, continuation) = AsyncStream<String>.makeStream(
                bufferingPolicy: .bufferingNewest(Self.maxBufferedStderrLines)
            )
            stderrLines = stream
            stderrContinuation = continuation
            let buffer = Mutex<String>("")
            stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty {
                    handle.readabilityHandler = nil
                    let remainder = buffer.withLock { current -> String in
                        let value = current
                        current = ""
                        return value
                    }
                    if !remainder.isEmpty {
                        continuation.yield(remainder)
                    }
                    continuation.finish()
                    return
                }
                guard let chunk = String(data: data, encoding: .utf8) else {
                    return
                }
                let readyLines = buffer.withLock { current -> [String] in
                    current.append(chunk)
                    var lines: [String] = []
                    while let newline = current.firstIndex(of: "\n") {
                        lines.append(String(current[..<newline]))
                        current.removeSubrange(...newline)
                    }
                    if current.utf8.count > Self.maxBufferedPartialLineBytes {
                        current = String(current.suffix(Self.maxBufferedPartialLineBytes))
                    }
                    return lines
                }
                for line in readyLines {
                    continuation.yield(line)
                }
            }
        }

        public func terminate() async {
            stderrContinuation.finish()
            let isFirstCall = terminatedState.withLock { isTerminated -> Bool in
                defer { isTerminated = true }
                return !isTerminated
            }
            guard isFirstCall, process.isRunning else {
                _ = await exit.value
                return
            }
            process.terminate()
            let forcedEnd = Task { [process, grace] in
                try await Task.sleep(for: grace)
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
            }
            _ = await exit.value
            forcedEnd.cancel()
        }

        public func waitUntilExit() async -> Int32 {
            await exit.value
        }
    }

    public struct SystemCloudflaredProcessRunner: CloudflaredProcessRunning {
        public init() {}

        public func launch(
            _ request: CloudflaredProcessLaunch
        ) throws(NetworkAdapterError) -> any CloudflaredProcessHandle {
            try SystemCloudflaredProcessHandle.launch(request, readsStandardOutput: false)
        }
    }

    public struct SystemCloudflaredProvisioningRunner: CloudflaredProvisioningProcessRunning {
        private let grace: Duration

        public init(grace: Duration = SystemCloudflaredProcessHandle.terminationGrace) {
            self.grace = grace
        }

        public func launch(
            _ request: CloudflaredProcessLaunch
        ) throws(NetworkAdapterError) -> any CloudflaredProvisioningProcessHandle {
            try SystemCloudflaredProcessHandle.launch(request, readsStandardOutput: true, grace: grace)
        }
    }
#endif
