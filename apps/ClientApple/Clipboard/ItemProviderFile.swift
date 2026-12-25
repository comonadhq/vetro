import Foundation
import Synchronization

final class FileLoad: Sendable {
    private struct State {
        var isCancelled = false
        var progress: Progress?
        var waiter: CheckedContinuation<URL?, Never>?
    }

    private let state = Mutex(State())

    var fraction: Double {
        state.withLock { $0.progress }?.fractionCompleted ?? 0
    }

    var isCancelled: Bool {
        state.withLock { $0.isCancelled }
    }

    func attach(_ progress: Progress) {
        let isLate = state.withLock { state in
            state.progress = progress
            return state.isCancelled
        }
        if isLate {
            progress.cancel()
        }
    }

    func cancel() {
        state.withLock { state in
            state.isCancelled = true
            return state.progress
        }?.cancel()
        finish(with: nil)
    }

    func result(of copy: Task<URL, any Error>) async -> URL? {
        await withCheckedContinuation { continuation in
            let isCancelled = state.withLock { state in
                state.waiter = continuation
                return state.isCancelled
            }
            if isCancelled {
                finish(with: nil)
            } else {
                Task { await finish(with: try? copy.value) }
            }
        }
    }

    private func finish(with url: URL?) {
        state.withLock { state in
            defer { state.waiter = nil }
            return state.waiter
        }?.resume(returning: url)
    }
}

@MainActor
extension NSItemProvider {
    func copyFile(ofType type: String, into folder: URL, load: FileLoad = FileLoad()) async throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let progress = loadFileRepresentation(forTypeIdentifier: type) { url, error in
                    continuation.resume(with: Result {
                        guard let url else {
                            throw error ?? CocoaError(.fileReadUnknown)
                        }
                        let target = folder.appending(path: url.lastPathComponent)
                        try? FileManager.default.removeItem(at: target)
                        try FileManager.default.moveItem(at: url, to: target)
                        return target
                    })
                }
                load.attach(progress)
            }
        } onCancel: {
            load.cancel()
        }
    }
}
