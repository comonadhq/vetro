import AVFAudio
import Foundation
import Testing
@testable import VetroLocalModel

struct OfflineSpeechTests {
    @Test("A late audio callback cannot load the speech model after shutdown")
    func closedDecoder() async {
        let model = OfflineSpeech(folder: URL.temporaryDirectory.appending(path: UUID().uuidString))
        await model.shutdown()
        await model.unload()
        await #expect(throws: CancellationError.self) {
            try await model.recognize([0.1], language: "en")
        }
        await #expect(throws: CancellationError.self) { try await model.prepare() }
    }

    @Test("Invalid input and unverified weights never reach the speech runtime")
    func limits() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = OfflineSpeech(folder: folder)
        #expect(OfflineSpeech.supports("en"))
        #expect(OfflineSpeech.supports("fr"))
        #expect(!OfflineSpeech.supports("auto"))
        #expect(!OfflineSpeech.supports("en-US"))
        #expect(try await model.recognize([], language: "en").isEmpty)
        await #expect(throws: ModelError.inference) { try await model.recognize([.nan], language: "en") }
        for invalid in [
            [""],
            ["Stop\0Resume"],
            ["Stop\nPause"],
            [String(repeating: "a", count: 49)],
            Array(repeating: "Pause", count: 14)
        ] {
            await #expect(throws: ModelError.inference) {
                try await model.recognize([0.1], language: "en", commands: invalid)
            }
        }
        await #expect(throws: ModelError.inference) {
            try await model.recognize([Float](repeating: 0, count: 480_001), language: "en")
        }
        let file = folder.appending(path: "ggml-base.bin")
        try Data("Incomplete".utf8).write(to: file)
        #expect(!model.asset.installed && model.asset.exists)
        await #expect(throws: ModelError.invalidFile) { try await model.prepare() }
        try await model.remove()
        #expect(!model.asset.exists)
    }

    @Test(
        "A verified multilingual download transcribes a synthesized appointment request with no microphone",
        .enabled(if: ProcessInfo.processInfo.environment["VETRO_SPEECH_TEST"] != nil)
    )
    func sample() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["VETRO_SPEECH_TEST"])
        let folder = URL(filePath: path, directoryHint: .isDirectory)
        let model = OfflineSpeech(folder: folder)
        if !model.asset.installed { try await model.install { _ in } }
        try #require(model.asset.installed)
        let file = try AVAudioFile(forReading: folder.appending(path: "phrase.wav"))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 160_000))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        let words = try await model.recognize(samples, language: "en")
        #expect(words.localizedStandardContains("calendar"), "\(words)")
        #expect(words.localizedStandardContains("tomorrow"), "\(words)")
        await model.unload()
    }
}
