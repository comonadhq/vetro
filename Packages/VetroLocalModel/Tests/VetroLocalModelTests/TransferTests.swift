import Foundation
import Testing
@testable import VetroLocalModel

struct TransferTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var file: URL { folder.appending(path: "weights.gguf") }

    private func response(_ status: Int, range: String? = nil, size: Int) throws -> HTTPURLResponse {
        let url = try #require(URL(string: "https://huggingface.co/model"))
        var headers = ["Content-Length": String(size)]
        headers["Content-Range"] = range
        return try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
    }

    private func prepare() throws -> ModelDownload {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let model = ModelDownload(file: file)
        try Data("installed".utf8).write(to: model.file)
        return model
    }

    @Test("A dropped connection saves exactly the received bytes and a new transfer requests the rest")
    func resume() throws {
        let model = try prepare()
        defer { try? FileManager.default.removeItem(at: folder) }
        var first = ModelTransfer(file: model.partial, offset: 0, length: 8)
        try first.open(response(200, size: 8))
        #expect(try first.append(Data("abc".utf8)) == 37)
        #expect(throws: ModelError.download) { try first.finish() }
        let reopened = ModelDownload(file: file)
        #expect(reopened.savedBytes == 3)
        var next = ModelTransfer(file: model.partial, offset: reopened.savedBytes, length: 8)
        let reply = try response(206, range: "bytes 3-7/8", size: 5)
        let request = try next.request(for: #require(reply.url))
        #expect(request.value(forHTTPHeaderField: "Range") == "bytes=3-")
        try next.open(reply)
        #expect(try next.append(Data("defgh".utf8)) == 99)
        try next.finish()
        #expect(try Data(contentsOf: model.partial) == Data("abcdefgh".utf8))
        #expect(try Data(contentsOf: file) == Data("installed".utf8))
    }

    @Test("A full response to a range request starts over and cannot overrun the expected size")
    func restart() throws {
        let model = try prepare()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("old".utf8).write(to: model.partial)
        var next = ModelTransfer(file: model.partial, offset: model.savedBytes, length: 4)
        try next.open(response(200, size: 4))
        #expect(throws: ModelError.download) { try next.append(Data("toobig".utf8)) }
        #expect(try next.append(Data("full".utf8)) == 99)
        try next.finish()
        #expect(try Data(contentsOf: model.partial) == Data("full".utf8))
    }

    @Test("An incorrect byte range or size cannot touch the partial download")
    func mismatched() throws {
        let model = try prepare()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("abc".utf8).write(to: model.partial)
        for reply in try [
            response(206, range: "bytes 0-4/8", size: 5), response(206, size: 5),
            response(206, range: "bytes 3-7/8", size: 4), response(416, size: 0), response(200, size: 1)
        ] {
            var next = ModelTransfer(file: model.partial, offset: model.savedBytes, length: 8)
            #expect(throws: ModelError.download) { try next.open(reply) }
        }
        #expect(try Data(contentsOf: model.partial) == Data("abc".utf8))
    }

    @Test("A full but invalid replacement is discarded before installation and leaves the old model alone")
    func replacement() async throws {
        let model = try prepare()
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: model.partial)
        let handle = try FileHandle(forWritingTo: model.partial)
        try handle.truncate(atOffset: UInt64(ModelDownload.bytes))
        try handle.close()
        await #expect(throws: ModelError.invalidFile) { try await model.fetch { _ in } }
        #expect(!FileManager.default.fileExists(atPath: model.partial.path))
        #expect(try Data(contentsOf: file) == Data("installed".utf8))
    }

    @Test(
        "Resume the end of the pinned model from its file host and verify it in a temporary directory",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_RESUME"] != nil)
    )
    func resumeFromHost() async throws {
        let source = try #require(ProcessInfo.processInfo.environment["VETRO_TEST_RESUME"])
        let model = try prepare()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.copyItem(at: URL(filePath: source), to: model.partial)
        let handle = try FileHandle(forWritingTo: model.partial)
        try handle.truncate(atOffset: UInt64(ModelDownload.bytes - 2_097_152))
        try handle.close()
        let local = LocalControlModel(file: file)
        try await local.install { _ in }
        #expect(model.installed)
        #expect(model.savedBytes == 0)
        #expect(try Data(contentsOf: model.file, options: .alwaysMapped).count == Int(ModelDownload.bytes))
    }
}

extension TransferTests {
    @Test("Pause cancels a stalled transfer and the next request appends the remaining bytes only")
    func pauseDownload() async throws {
        let model = try prepare()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = try #require(URL(string: "https://huggingface.co/model"))
        let first = ModelTransfer(file: model.partial, offset: 0, length: 8)
        let task = Task {
            try await DownloadProgress.receive(first, from: url, configuration: Self.stub()) { _ in }
        }
        defer { task.cancel() }
        let deadline = ContinuousClock.now + .seconds(3)
        while model.savedBytes < 3, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        try #require(model.savedBytes == 3)
        let next = ModelTransfer(file: model.partial, offset: model.savedBytes, length: 8)
        try await DownloadProgress.receive(next, from: url, configuration: Self.stub()) { _ in }
        #expect(try Data(contentsOf: model.partial) == Data("abcdefgh".utf8))
        #expect(try Data(contentsOf: model.file) == Data("installed".utf8))
    }

    private static func stub() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StalledModelHost.self]
        config.timeoutIntervalForResource = 5
        return config
    }
}

private final class StalledModelHost: URLProtocol {
    override static func canInit(with _: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let resumed = request.value(forHTTPHeaderField: "Range") == "bytes=3-"
        var headers = resumed ? ["Content-Length": "5", "Content-Range": "bytes 3-7/8"] : ["Content-Length": "8"]
        headers["Content-Type"] = "application/octet-stream"
        guard let url = request.url,
              let response = HTTPURLResponse(
                  url: url, statusCode: resumed ? 206 : 200, httpVersion: nil, headerFields: headers
              ) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data((resumed ? "defgh" : "abc").utf8))
        if resumed { client?.urlProtocolDidFinishLoading(self) }
    }
}
