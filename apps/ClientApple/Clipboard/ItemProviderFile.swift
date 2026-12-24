import Foundation
import Synchronization

final class FileLoad: Sendable {
    private let state = Mutex<(isCancelled: Bool, progress: Progress?)>((false, nil))

    var fraction: Double {
        state.withLock { $0.progress }?.fractionCompleted ?? 0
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
