import Foundation

enum HostRunEnd: Equatable, Sendable {
    case quit
    case fault
}

final class HostRunLock {
    static let fileName = "run.lock"
    private static let quitMark = Data("quit".utf8)

    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }

    static func defaultURL(bundleIdentifier: String) -> URL {
        URL.applicationSupportDirectory
            .appending(path: bundleIdentifier, directoryHint: .isDirectory)
            .appending(path: fileName)
    }

    static func hold(at url: URL, tries: Int = 20) -> HostRunLock? {
        guard let lock = openFile(at: url) else {
            return nil
        }
        for _ in 0 ..< tries {
            if flock(lock.descriptor, LOCK_EX | LOCK_NB) == 0 {
                return ftruncate(lock.descriptor, 0) == 0 ? lock : nil
            }
            usleep(50000)
        }
        return nil
    }

    static func waitForEnd(at url: URL) -> HostRunEnd? {
        guard let lock = openFile(at: url) else {
            return nil
        }
        while flock(lock.descriptor, LOCK_EX) != 0 {
            guard errno == EINTR else {
                return nil
            }
        }
        return try? Data(contentsOf: url) == quitMark ? .quit : .fault
    }

    static func clearQuitMark(at url: URL) {
        _ = hold(at: url, tries: 1)
    }

    static func isHeld(at url: URL) -> Bool {
        guard let lock = openFile(at: url) else {
            return false
        }
        return flock(lock.descriptor, LOCK_EX | LOCK_NB) != 0
    }

    func markQuit() {
        _ = Self.quitMark.withUnsafeBytes { bytes in
            pwrite(descriptor, bytes.baseAddress, bytes.count, 0)
        }
    }

    private static func openFile(at url: URL) -> HostRunLock? {
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let path = url.path(percentEncoded: false)
        return openOwnFile(at: path) ?? (removeForeignEntry(at: path) ? openOwnFile(at: path) : nil)
    }

    private static func openOwnFile(at path: String) -> HostRunLock? {
        let descriptor = open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard descriptor >= 0 else {
            return nil
        }
        let lock = HostRunLock(descriptor: descriptor)
        var file = stat()
        return fstat(descriptor, &file) == 0 && isOwnFile(file) ? lock : nil
    }

    private static func removeForeignEntry(at path: String) -> Bool {
        var entry = stat()
        return lstat(path, &entry) == 0 && !isOwnFile(entry) && unlink(path) == 0
    }

    private static func isOwnFile(_ file: stat) -> Bool {
        file.st_mode & S_IFMT == S_IFREG && file.st_nlink == 1
    }
}
