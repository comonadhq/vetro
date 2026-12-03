import Foundation

public enum VirtualDisplaySerialError: Error, Equatable, Sendable {
    case persistenceFailed(String)
    case serialExhausted
}

public protocol VirtualDisplaySerialStoring: Sendable {
    func reserveNextSerial() throws(VirtualDisplaySerialError) -> UInt32
}

public final class FileVirtualDisplaySerialStore: VirtualDisplaySerialStoring, @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL = FileVirtualDisplaySerialStore.defaultURL()) {
        self.fileURL = fileURL
    }

    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Vetro", isDirectory: true)
            .appendingPathComponent("virtual-display-serial.dat", isDirectory: false)
    }

    public func reserveNextSerial() throws(VirtualDisplaySerialError) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }

        let current = try readCurrentSerial()
        guard current < UInt32.max else {
            throw .serialExhausted
        }
        let next = current + 1
        try persistSerial(next)
        return next
    }

    private func readCurrentSerial() throws(VirtualDisplaySerialError) -> UInt32 {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return 0
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw .persistenceFailed("read failed: \(error.localizedDescription)")
        }
        guard let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let parsed = UInt32(text)
        else {
            throw .persistenceFailed("corrupted virtual display serial file")
        }
        return parsed
    }

    private func persistSerial(_ value: UInt32) throws(VirtualDisplaySerialError) {
        let directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let payload = Data("\(value)\n".utf8)
            try payload.write(to: fileURL, options: [.atomic])
        } catch {
            throw .persistenceFailed("write failed: \(error.localizedDescription)")
        }
    }
}
