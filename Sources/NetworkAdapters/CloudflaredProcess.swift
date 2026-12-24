import Foundation
import Synchronization

#if os(macOS)
    public final class SystemCloudflaredProcessHandle: CloudflaredProcessHandle, CloudflaredProvisioningProcessHandle {
        static let maxBufferedStderrLines = 256
        static let maxBufferedPartialLineBytes = 16384

        public let stderrLines: AsyncStream<String>
        public var outputLines: AsyncStream<String> { stderrLines }

        private let stderrContinuation: AsyncStream<String>.Continuation
        private let process: Process
        private let stderrPipe: Pipe
        private let terminatedState = Mutex<Bool>(false)

        static func launch(
            _ request: CloudflaredProcessLaunch,
            readsStandardOutput: Bool
        ) throws(NetworkAdapterError) -> SystemCloudflaredProcessHandle {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = request.executableURL
            process.arguments = request.arguments
            process.environment = ProcessInfo.processInfo.environment.merging(request.environment) { _, new in new }
            process.standardOutput = readsStandardOutput ? pipe : FileHandle.nullDevice
            process.standardError = pipe
            do {
                try process.run()
            } catch {
                throw .cloudflaredUnavailable("failed to start cloudflared: \(error.localizedDescription)")
            }
            return SystemCloudflaredProcessHandle(process: process, stderrPipe: pipe)
        }

        private init(process: Process, stderrPipe: Pipe) {
            self.process = process
            self.stderrPipe = stderrPipe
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
            let shouldTerminate = terminatedState.withLock { done -> Bool in
                if done {
                    return false
                }
                done = true
                return true
            }
            guard shouldTerminate else {
                return
            }
            stderrPipe.fileHandleForReading.readabilityHandler = nil
            stderrContinuation.finish()
            if process.isRunning {
                process.terminate()
            }
        }

        public func waitUntilExit() async -> Int32 {
            await withCheckedContinuation { continuation in
                if !process.isRunning {
                    continuation.resume(returning: process.terminationStatus)
                    return
                }
                process.terminationHandler = { finished in
                    continuation.resume(returning: finished.terminationStatus)
                }
            }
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
        public init() {}

        public func launch(
            _ request: CloudflaredProcessLaunch
        ) throws(NetworkAdapterError) -> any CloudflaredProvisioningProcessHandle {
            try SystemCloudflaredProcessHandle.launch(request, readsStandardOutput: true)
        }
    }
#endif
