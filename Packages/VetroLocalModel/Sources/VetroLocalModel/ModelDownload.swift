import CryptoKit
import Foundation
import Synchronization

public enum ModelError: Error, Equatable {
    case download, space, invalidFile, tooLong, inference, busy
}

public struct ModelDownload: Sendable {
    public static let bytes: Int64 = 2_497_280_256
    private static let digest = "7485fe6f11af29433bc51cab58009521f205840f5b4ae3a32fa7f92e8534fdf5"
    private static let name = "Qwen3-4B-Q4_K_M.gguf"
    private static let revision = "bc640142c66e1fdd12af0bd68f40445458f3869b"
    private static let source = "https://huggingface.co/Qwen/Qwen3-4B-GGUF/resolve/\(revision)/\(name)"

    let file: URL

    public init() {
        file = URL.applicationSupportDirectory
            .appending(path: "uk.co.comonad.vetro.host/Models/\(Self.name)")
    }

    init(file: URL) {
        self.file = file
    }

    public var exists: Bool {
        FileManager.default.fileExists(atPath: file.path)
    }

    public var installed: Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file.path) else { return false }
        return attributes[.type] as? FileAttributeType == .typeRegular && attributes[.size] as? Int64 == Self.bytes
    }

    func verify(_ url: URL) throws {
        guard ModelDownload(file: url).installed else {
            throw ModelError.invalidFile
        }
        let stream = try FileHandle(forReadingFrom: url)
        defer { try? stream.close() }
        var hash = SHA256()
        while let data = try stream.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == Self.digest else {
            throw ModelError.invalidFile
        }
    }

    func fetch(progress: @escaping @Sendable (Int) -> Void) async throws {
        try Task.checkCancellation()
        let space = try FileManager.default.temporaryDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        )
        if let available = space.volumeAvailableCapacityForImportantUsage, available < Self.bytes {
            throw ModelError.space
        }
        guard let url = URL(string: Self.source), DownloadProgress.allows(url) else { throw ModelError.download }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 1800
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let delegate = DownloadProgress(progress: progress)
        let (temp, response) = try await session.download(from: url, delegate: delegate)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.url.map(DownloadProgress.allows) == true else { throw ModelError.download }
        try verify(temp)
        try Task.checkCancellation()
        let folder = file.deletingLastPathComponent()
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let staging = folder.appending(path: UUID().uuidString)
        try files.moveItem(at: temp, to: staging)
        defer { try? files.removeItem(at: staging) }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: staging.path)
        try Task.checkCancellation()
        if files.fileExists(atPath: file.path) {
            _ = try files.replaceItemAt(file, withItemAt: staging)
        } else {
            try files.moveItem(at: staging, to: file)
        }
    }
}

final class DownloadProgress: NSObject, URLSessionDownloadDelegate {
    private let lastPercent = Mutex(-1)
    let progress: @Sendable (Int) -> Void

    init(progress: @escaping @Sendable (Int) -> Void) {
        self.progress = progress
    }

    static func allows(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else { return false }
        return host == "huggingface.co" || host.hasSuffix(".huggingface.co") || host.hasSuffix(".hf.co")
    }

    func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(request.url.map(Self.allows) == true ? request : nil)
    }

    func urlSession(
        _: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite expected: Int64
    ) {
        guard totalBytesWritten <= ModelDownload.bytes, expected < 0 || expected == ModelDownload.bytes else {
            downloadTask.cancel()
            return
        }
        let percent = Int(totalBytesWritten * 100 / ModelDownload.bytes)
        let changed = lastPercent.withLock { previous in
            guard percent > previous else { return false }
            previous = percent
            return true
        }
        if changed { progress(percent) }
    }

    func urlSession(_: URLSession, downloadTask _: URLSessionDownloadTask, didFinishDownloadingTo _: URL) {}
}
