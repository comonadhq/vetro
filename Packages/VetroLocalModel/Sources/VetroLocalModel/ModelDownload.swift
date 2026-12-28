import CryptoKit
import Foundation

public enum ModelError: Error, Equatable {
    case download, space, invalidFile, tooLong, inference, busy
}

public struct ModelDownload: Sendable {
    public static let bytes = ModelRelease.original.bytes
    static var root: URL {
        URL.applicationSupportDirectory.appending(path: "uk.co.comonad.vetro.host/Models")
    }

    let file: URL
    let release: ModelRelease
    private let source: String

    public init() {
        self = ModelLibrary().current
    }

    init(file: URL, release: ModelRelease = .original, source: String? = nil) {
        self.file = file
        self.release = release
        self.source = source ?? "https://huggingface.co/\(ModelRelease.repository)/resolve/"
            + release.revision + "/" + ModelRelease.fileName
    }

    public var version: ModelRelease { release }
    public static var pendingUpdate: ModelRelease? { ModelLibrary().staged?.release }
    public static var updateBytes: Int64 {
        guard let staged = ModelLibrary().staged else { return 0 }
        return staged.installed ? staged.release.bytes : staged.savedBytes
    }

    public var exists: Bool {
        FileManager.default.fileExists(atPath: file.path)
    }

    public var installed: Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) else { return false }
        return attributes[.type] as? FileAttributeType == .typeRegular && attributes[.size] as? Int64 == release.bytes
    }

    func verify(_ url: URL) throws {
        guard ModelDownload(file: url, release: release).installed else {
            throw ModelError.invalidFile
        }
        let stream = try FileHandle(forReadingFrom: url)
        defer { try? stream.close() }
        var hash = SHA256()
        while let data = try stream.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == release.digest else {
            throw ModelError.invalidFile
        }
    }

    var partial: URL { file.appendingPathExtension("partial") }

    public var savedBytes: Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: partial.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              attributes[.referenceCount] as? Int == 1,
              let count = attributes[.size] as? Int64, count <= release.bytes else { return 0 }
        return count
    }

    func fetch(progress: @escaping @Sendable (Int) -> Void, validate: (URL) throws -> Void = { _ in }) async throws {
        try Task.checkCancellation()
        let folder = file.deletingLastPathComponent()
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let offset = savedBytes
        if offset < release.bytes {
            let space = try folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            if let available = space.volumeAvailableCapacityForImportantUsage, available < release.bytes - offset {
                throw ModelError.space
            }
            guard let url = URL(string: source), DownloadProgress.allows(url) else { throw ModelError.download }
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil
            config.urlCredentialStorage = nil
            config.urlCache = nil
            config.timeoutIntervalForResource = 1800
            let stream = ModelTransfer(file: partial, offset: offset, length: release.bytes)
            try await DownloadProgress.receive(stream, from: url, configuration: config, progress: progress)
        }
        try Task.checkCancellation()
        progress(100)
        do {
            try verify(partial)
            try validate(partial)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try files.removeItem(at: partial)
            throw ModelError.invalidFile
        }
        try Task.checkCancellation()
        if exists {
            guard try files.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType == .typeRegular
            else { throw ModelError.invalidFile }
            _ = try files.replaceItemAt(file, withItemAt: partial, options: .usingNewMetadataOnly)
        } else {
            try files.moveItem(at: partial, to: file)
        }
    }

    func remove() throws {
        let files = FileManager.default
        for item in [partial, file] where files.fileExists(atPath: item.path) {
            guard try files.attributesOfItem(atPath: item.path)[.type] as? FileAttributeType == .typeRegular
            else { throw ModelError.invalidFile }
            try files.removeItem(at: item)
        }
    }
}
