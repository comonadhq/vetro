import Foundation

public struct ModelRelease: Codable, Equatable, Sendable {
    static let repository = "Qwen/Qwen3-4B-GGUF"
    static let fileName = "Qwen3-4B-Q4_K_M.gguf"
    static let original = ModelRelease(
        revision: "bc640142c66e1fdd12af0bd68f40445458f3869b",
        digest: "7485fe6f11af29433bc51cab58009521f205840f5b4ae3a32fa7f92e8534fdf5",
        bytes: 2_497_280_256,
        date: Date(timeIntervalSince1970: 1_747_809_143)
    )

    public let revision: String
    public let digest: String
    public let bytes: Int64
    public let date: Date

    var valid: Bool {
        revision.wholeMatch(of: /[0-9a-f]{40}/) != nil && digest.wholeMatch(of: /[0-9a-f]{64}/) != nil
            && (2_000_000_000 ... 3_000_000_000).contains(bytes) && date >= Self.original.date
            && date <= Date.now.addingTimeInterval(300)
    }

    func supersedes(_ active: Self) -> Bool {
        valid && date > active.date && revision != active.revision && digest != active.digest
            && digest != Self.original.digest && revision != Self.original.revision
    }

    static func parse(_ data: Data) throws -> Self {
        let listing = try JSONDecoder().decode(Listing.self, from: data)
        let matches = listing.siblings.filter { $0.rfilename == fileName }
        guard listing.id == repository, listing.identity == "68187b5488dd6c8bce222ee6",
              matches.count == 1, let file = matches.first, let lfs = file.lfs, file.size == lfs.size,
              let date = try? Date(
                  listing.lastModified,
                  strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)
              )
        else { throw ModelError.invalidFile }
        let release = Self(revision: listing.sha, digest: lfs.sha256, bytes: lfs.size, date: date)
        guard release.valid else { throw ModelError.invalidFile }
        return release
    }

    static func lookup(revision: String? = nil) async throws -> Self {
        let path = revision.map { "/revision/" + $0 } ?? ""
        guard let url = URL(string: "https://huggingface.co/api/models/\(repository)\(path)?blobs=true")
        else { throw ModelError.download }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config, delegate: DirectLookup(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == url,
              response.expectedContentLength <= 524_288 else { throw ModelError.download }
        var body = Data()
        for try await byte in bytes {
            guard body.count < 524_288 else { throw ModelError.download }
            body.append(byte)
        }
        return try parse(body)
    }
}

private final class DirectLookup: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession,
        task _: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

private struct LargeFile: Decodable {
    let sha256: String
    let size: Int64
}

private struct File: Decodable {
    let rfilename: String
    let size: Int64
    let lfs: LargeFile?
}

private struct Listing: Decodable {
    enum CodingKeys: String, CodingKey {
        case identity = "_id"
        case id, sha, lastModified, siblings
    }

    let identity: String
    let id: String
    let sha: String
    let lastModified: String
    let siblings: [File]
}
