import Foundation
import Testing
@testable import VetroLocalModel

struct ModelTests {
    @Test("The model only follows secure redirects to its file hosts [control:ask-download-hosts]")
    func hosts() throws {
        for address in ["https://huggingface.co/model", "https://cas-bridge.xethub.hf.co/weights"] {
            #expect(try DownloadProgress.allows(#require(URL(string: address))))
        }
        for address in [
            "http://huggingface.co/model", "https://user@huggingface.co/model", "https://example.org/model",
            "https://otherhuggingface.co/model", "https://cdn.hf.co:5000/model", "https://hf.co.example.org/file"
        ] {
            #expect(try !DownloadProgress.allows(#require(URL(string: address))))
        }
    }

    @Test("Cancellation leaves an existing file untouched and removal is safe to repeat [control:ask-download-cancel]")
    func cancelledDownload() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let data = Data("previous".utf8)
        try data.write(to: file)
        let local = LocalControlModel(file: file)
        let download = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await local.install { _ in }
        }
        await #expect(throws: CancellationError.self) { try await download.value }
        #expect(try Data(contentsOf: file) == data)
        try await local.remove()
        try await local.remove()
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test(
        "The full download verifies, loads and can be removed [control:ask-download-install]",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_DOWNLOAD"] == "1")
    )
    func downloadAndRemove() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "test.gguf")
        let local = LocalControlModel(file: file)
        try await local.install { _ in }
        #expect(ModelDownload(file: file).installed)
        let controls = ["Search (field)", "Today (button)", "Next Month (button)"]
        let answer = try await local.pick(from: controls, for: "Go back to today's date", in: "Calendar")
        #expect(answer == "Today (button)")
        try await local.remove()
        #expect(!ModelDownload(file: file).installed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @Test(
        "A downloaded model can only return a control from this screen [control:ask-local-pick]",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_MODEL"] != nil)
    )
    func localInference() async throws {
        guard let path = ProcessInfo.processInfo.environment["VETRO_TEST_MODEL"] else { return }
        let model = LocalControlModel(file: URL(filePath: path))
        let names = ["Delete (button)", "Search (field)", "Today (button)", "Next Month (button)"]
        let answer = try await model.pick(from: names, for: "Go back to today's date", in: "Calendar")
        #expect(answer == "Today (button)")
        #expect(try await model.pick(from: [], for: "Next Month", in: "Calendar") == nil)
    }

    @Test("The model rejects a truncated or altered file [control:ask-download-digest]")
    func corruptModel() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("GGUF".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let model = LocalControlModel(file: url)
        await #expect(throws: ModelError.invalidFile) {
            try await model.pick(from: ["Search"], for: "Find", in: "Notes")
        }
        let stream = try FileHandle(forWritingTo: url)
        try stream.truncate(atOffset: UInt64(ModelDownload.bytes))
        try stream.close()
        #expect(ModelDownload(file: url).installed)
        await #expect(throws: ModelError.invalidFile) {
            try await model.pick(from: ["Search"], for: "Find", in: "Notes")
        }
    }
}
