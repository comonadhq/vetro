import Foundation
import SpeechRuntime

public actor OfflineSpeech {
    public static let bytes: Int64 = 147_951_465
    private static let name = "ggml-base.bin"
    private let download: ModelDownload
    private var decoder: SpeechDecoder?
    private var busy = false
    private var closed = false

    public init() {
        self.init(folder: ModelDownload.root)
    }

    public init(folder: URL) {
        let release = ModelRelease(
            revision: "5359861c739e955e79d9a303bcbc70fb988958b1",
            digest: "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe",
            bytes: Self.bytes,
            date: Date(timeIntervalSince1970: 1_730_226_317)
        )
        download = ModelDownload(
            file: folder.appending(path: Self.name),
            release: release,
            source: "https://huggingface.co/ggerganov/whisper.cpp/resolve/\(release.revision)/\(Self.name)"
        )
    }

    public func install(progress: @escaping @Sendable (Int) -> Void) async throws {
        guard !closed else { throw CancellationError() }
        guard !busy, !download.exists else { throw ModelError.busy }
        busy = true
        defer { busy = false }
        try await download.fetch(progress: progress) { file in
            _ = try SpeechDecoder(file: file)
        }
    }

    public func remove() throws {
        guard !busy else { throw ModelError.busy }
        decoder = nil
        try download.remove()
    }

    public func unload() { decoder = nil }

    public func shutdown() {
        closed = true
        unload()
    }

    public func prepare() throws {
        guard !closed else { throw CancellationError() }
        guard decoder == nil else { return }
        try download.verify(download.file)
        decoder = try SpeechDecoder(file: download.file)
        try Task.checkCancellation()
    }

    public static let languages = Set((0 ..< vetro_speech_language_count()).compactMap { index in
        vetro_speech_language(index).map { String(cString: $0) }
    })

    public static func supports(_ language: String) -> Bool { languages.contains(language) }

    public func recognize(_ samples: [Float], language: String, commands: [String] = []) throws -> String {
        try Task.checkCancellation()
        guard !samples.isEmpty else { return "" }
        guard samples.count <= 480_000, samples.allSatisfy(\.isFinite), Self.supports(language),
              commands.count <= Self.mostHints, commands.allSatisfy(Self.canHint) else {
            throw ModelError.inference
        }
        try prepare()
        guard let decoder else { throw ModelError.inference }
        let phrases = commands.isEmpty ? nil : commands.joined(separator: ". ") + "."
        return try decoder.recognize(samples, language: language, phrases: phrases)
    }

    public static let mostHints = 13

    public static func canHint(_ phrase: String) -> Bool {
        phrase.utf8.count <= 48 && phrase.contains(where: \.isLetter)
            && phrase.allSatisfy { $0.isLetter || $0 == " " }
    }
}

private final class SpeechDecoder {
    private let context: OpaquePointer

    init(file: URL) throws {
        guard let context = vetro_speech_open(file.path) else { throw ModelError.invalidFile }
        self.context = context
    }

    deinit { vetro_speech_close(context) }

    func recognize(_ samples: [Float], language: String, phrases: String?) throws -> String {
        let threads = Int32(max(1, min(6, ProcessInfo.processInfo.activeProcessorCount - 2)))
        let count = vetro_speech_run(context, samples, Int32(samples.count), language, phrases, threads) { _ in
            Task.isCancelled
        }
        try Task.checkCancellation()
        guard count >= 0 else { throw ModelError.inference }
        var words = ""
        for index in 0 ..< count {
            if let part = vetro_speech_segment(context, index) {
                words += String(cString: part)
            }
        }
        return words.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public extension OfflineSpeech {
    nonisolated var asset: ModelDownload { download }
}
