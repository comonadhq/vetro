import Foundation
import Synchronization

final class MadeFolders: Sendable {
    let main = URL(fileURLWithPath: "/tmp/vetro-test-\(UUID().uuidString.prefix(8))")
    private let others = Mutex<[URL]>([])

    func add(_ folder: URL) {
        others.withLock { $0.append(folder) }
    }

    deinit {
        for folder in [main] + others.withLock(\.self) {
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
