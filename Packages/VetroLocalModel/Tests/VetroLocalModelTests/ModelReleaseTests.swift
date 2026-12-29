import CryptoKit
import Foundation
import Testing
@testable import VetroLocalModel

struct ModelReleaseTests {
    private let revision = String(repeating: "a", count: 40)
    private let digest = String(repeating: "b", count: 64)
    private var listing: String {
        """
        {"id":"Qwen/Qwen3-4B-GGUF","_id":"68187b5488dd6c8bce222ee6",
        "sha":"\(revision)","lastModified":"2025-07-01T03:15:00.000Z","siblings":[
        {"rfilename":"Qwen3-4B-Q4_K_M.gguf","size":2497280256,"lfs":{"size":2497280256,"sha256":"\(digest)"}}]}
        """
    }

    @Test("Updates must identify the original publisher, one file, its digest and a newer immutable revision")
    func identity() throws {
        let next = try ModelRelease.parse(Data(listing.utf8))
        #expect(next.supersedes(.original))
        #expect(!next.supersedes(next))
        for (from, to) in [
            ("Qwen/", "Mirror/"), ("68187b", "98187b"), ("Q4_K_M", "Q4_K_S"), (revision, "../model"),
            (digest, "bad"), ("2497280256", "3000000001"), ("2025-07", "2023-07"), ("2025-07", "2090-07")
        ] {
            let value = listing.replacingOccurrences(of: from, with: to)
            #expect(throws: (any Error).self) { try ModelRelease.parse(Data(value.utf8)) }
        }
        for (from, to) in [(revision, ModelRelease.original.revision), (digest, ModelRelease.original.digest)] {
            let value = listing.replacingOccurrences(of: from, with: to)
            #expect(try !ModelRelease.parse(Data(value.utf8)).supersedes(.original))
        }
    }

    @Test("An unfinished replacement survives relaunch and discard keeps the installed version")
    func restart() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try installed(at: root)
        let release = try ModelRelease.parse(Data(listing.utf8))
        let staged = try library.begin(release)
        try Data("prefix".utf8).write(to: staged.partial)
        let reopened = ModelLibrary(base: library.base)
        #expect(reopened.staged?.savedBytes == 6)
        #expect(throws: ModelError.invalidFile) { try reopened.activate(release, replacing: library.current) }
        #expect(reopened.current.installed)
        #expect(reopened.current.release == .original)
        try reopened.discard()
        #expect(reopened.staged == nil)
        #expect(staged.savedBytes == 0)
        #expect(reopened.current.installed)
    }

    @Test("A verified file that fails local inference cannot displace a working copy")
    func failSample() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try installed(at: root)
        let fixture = ModelRelease(
            revision: revision,
            digest: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            bytes: 3,
            date: .now
        )
        let candidate = ModelDownload(file: root.appending(path: "staged"), release: fixture)
        try Data("abc".utf8).write(to: candidate.partial)
        await #expect(throws: ModelError.invalidFile) {
            try await candidate.fetch(progress: { _ in }, validate: { _ in throw ModelError.inference })
        }
        #expect(!candidate.exists)
        #expect(candidate.savedBytes == 0)
        #expect(library.current.installed)
    }

    @Test("A completed resume replaces a prior file only after the new sample succeeds")
    func completeResume() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let fixture = ModelRelease(
            revision: revision,
            digest: "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            bytes: 3,
            date: .now
        )
        let item = ModelDownload(file: root.appending(path: "file"), release: fixture)
        try Data("old".utf8).write(to: item.file)
        try Data("abc".utf8).write(to: item.partial)
        try await item.fetch(progress: { _ in }, validate: { url in
            let staged = try Data(contentsOf: url)
            let active = try Data(contentsOf: item.file)
            #expect(staged == Data("abc".utf8))
            #expect(active == Data("old".utf8))
        })
        #expect(try Data(contentsOf: item.file) == Data("abc".utf8))
        #expect(item.savedBytes == 0)
    }

    @Test("Receipt switches the active file before cleanup and removal clears both slots")
    func activation() throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try installed(at: root)
        let release = try ModelRelease.parse(Data(listing.utf8))
        let prior = library.current
        let staged = try library.begin(release)
        try sparseFile(staged.file)
        try library.activate(release, replacing: prior)
        let reopened = ModelLibrary(base: library.base)
        #expect(reopened.current.release == release)
        #expect(reopened.current.installed)
        #expect(!prior.exists)
        #expect(reopened.staged == nil)
        try reopened.remove()
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test(
        "Publisher lookup agrees with an immutable revision without sending prompts",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_LOOKUP"] == "1")
    )
    func publisher() async throws {
        let latest = try await ModelRelease.lookup()
        #expect(try await ModelRelease.lookup(revision: latest.revision) == latest)
        #expect(latest == .original || latest.supersedes(.original))
    }

    private func installed(at root: URL) throws -> ModelLibrary {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let library = ModelLibrary(base: root.appending(path: "test.gguf"))
        try sparseFile(library.base)
        return library
    }

    private func sparseFile(_ file: URL) throws {
        try Data().write(to: file)
        let stream = try FileHandle(forWritingTo: file)
        defer { try? stream.close() }
        try stream.truncate(atOffset: UInt64(ModelDownload.bytes))
    }
}

extension ModelReleaseTests {
    @Test(
        "A staged local model passes a real sample before switching and loads after a restart",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_TEST_MODEL"] != nil)
    )
    func inferenceUpdate() async throws {
        let source = try #require(ProcessInfo.processInfo.environment["VETRO_TEST_MODEL"])
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let library = ModelLibrary(base: folder.appending(path: "base.gguf"))
        let fixture = folder.appending(path: "next.gguf")
        try files.copyItem(at: URL(filePath: source), to: library.base)
        try files.copyItem(at: library.base, to: fixture)
        let stream = try FileHandle(forWritingTo: fixture)
        try stream.seekToEnd()
        try stream.write(contentsOf: Data(repeating: 0, count: 32))
        try stream.close()
        let bytes = try Data(contentsOf: fixture, options: .alwaysMapped)
        let release = ModelRelease(
            revision: revision,
            digest: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(),
            bytes: Int64(bytes.count),
            date: .now
        )
        let model = LocalControlModel(file: library.base) { requested in
            guard requested == nil || requested == release.revision else { throw ModelError.invalidFile }
            return release
        }
        let offer = try await model.checkForUpdate()
        try #require(offer == release)
        try files.moveItem(at: fixture, to: library.item(release).partial)
        try await model.update(to: release) { _ in }
        #expect(try await model.checkForUpdate() == nil)
        #expect(library.current.release == release)
        #expect(!files.fileExists(atPath: library.base.path))
        let reopened = LocalControlModel(file: library.base)
        let names = ["Delete (button)", "Search (field)", "Today (button)", "Next Month (button)"]
        #expect(try await reopened.pick(from: names, for: "Go back to today's date", in: "Calendar") == names[2])
        try await reopened.remove()
        #expect(try files.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
