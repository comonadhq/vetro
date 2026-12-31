import AVFAudio
import Commander
import Foundation
import Observation
import Speech
import VetroLocalModel

@MainActor
@Observable
final class DesktopSpeech {
    enum Engine: String, CaseIterable {
        case apple = "Apple Speech"
        case whisper = "Whisper Base"
    }

    private static let key = "uk.co.comonad.vetro.host.speechEngine"
    static let size = ByteCountFormatter.string(fromByteCount: OfflineSpeech.bytes, countStyle: .file)
    private let defaults: UserDefaults?
    private let model = OfflineSpeech()
    let language = DesktopLanguageSetup()
    private var transfer: Task<Void, Never>?
    private var generation = UUID()
    private(set) var selected: Engine
    private(set) var installed: Bool
    private(set) var hasFile: Bool
    private(set) var saved: Int64
    private(set) var progress: Int?
    private(set) var failure: String?
    @ObservationIgnored var openInput: (@MainActor (MacAudioInput) -> any DictationInput)?
    var busy: Bool { transfer != nil }

    init(_ defaults: UserDefaults?) {
        self.defaults = defaults
        if defaults == nil { openInput = { _ in NoDictationInput() } }
        let available = defaults != nil && model.asset.installed
        installed = available
        hasFile = defaults != nil && model.asset.exists
        saved = defaults == nil ? 0 : model.asset.savedBytes
        selected = available && defaults?.string(forKey: Self.key) == Engine.whisper.rawValue ? .whisper : .apple
    }

    func select(_ engine: Engine) {
        guard engine == .apple || installed else { return }
        if engine != selected { language.cancel() }
        selected = engine
        defaults?.set(engine.rawValue, forKey: Self.key)
        if engine == .apple { Task { await model.unload() } }
    }

    func backend(_ input: MacAudioInput, reviewCommands: DesktopVoiceCommands? = nil) -> any DictationInput {
        if let openInput { return openInput(input) }
        return switch selected {
        case .apple: SpeechAnalyzerDictationBackend(microphone: input)
        case .whisper: DesktopSpeechInput(model: model, microphone: input, commands: reviewCommands)
        }
    }

    func download() {
        guard !busy, !hasFile, defaults != nil else { return }
        failure = nil
        let id = UUID()
        generation = id
        progress = Int(saved * 100 / OfflineSpeech.bytes)
        transfer = Task { [self] in
            defer { refresh() }
            do {
                try await model.install { [weak self] number in
                    Task { @MainActor in
                        guard let self, self.generation == id else { return }
                        self.progress = number
                    }
                }
            } catch ModelError.space {
                failure = "Free \(Self.size) on this Mac and try again."
            } catch ModelError.invalidFile {
                failure = "The speech model failed verification. Download it again."
            } catch {
                if !Task.isCancelled { failure = "Download interrupted. Check the connection and try again." }
            }
        }
    }

    func pause() { transfer?.cancel() }

    func shutdown() async {
        language.cancel()
        pause()
        await model.shutdown()
        await transfer?.value
    }

    func remove() {
        guard !busy, defaults != nil else { return }
        failure = nil
        select(.apple)
        transfer = Task {
            defer { refresh() }
            do { try await model.remove() } catch { failure = "Couldn’t remove the speech model." }
        }
    }

    private func refresh() {
        generation = UUID()
        installed = model.asset.installed
        hasFile = model.asset.exists
        saved = model.asset.savedBytes
        transfer = nil
        progress = nil
    }
}

@MainActor
@Observable
final class DesktopLanguageSetup {
    enum Status: Equatable {
        case checking, unavailable
        case missing(String), ready(String), downloading(String, Int), failed(String)
    }

    private(set) var status = Status.checking
    private var checkedLocale: Locale?
    private var transfer: Task<Void, Never>?
    private var generation = UUID()
    var busy: Bool { transfer != nil }

    static func availability(for preference: Locale) async -> Status {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: preference) else {
            return .unavailable
        }
        let module = DictationTranscriber(locale: locale, preset: .progressiveShortDictation)
        do {
            try await SpeechAnalyzerDictationBackend().checkInstallation(module, locale: locale)
            return .ready(locale.identifier(.bcp47))
        } catch let .needsDownload(name) {
            return .missing(name)
        } catch {
            return .unavailable
        }
    }

    func check(
        _ locale: Locale,
        using availability: @MainActor (Locale) async -> Status = DesktopLanguageSetup.availability
    ) async {
        guard !busy, !Task.isCancelled else { return }
        let id = UUID()
        generation = id
        if checkedLocale != locale { status = .checking }
        let result = await availability(locale)
        guard generation == id, !Task.isCancelled else { return }
        checkedLocale = locale
        status = result
    }

    func download(using backend: any OnDeviceDictationBackend = SpeechAnalyzerDictationBackend()) {
        guard !busy else { return }
        let name: String
        switch status {
        case let .missing(value), let .failed(value): name = value
        default: return
        }
        let id = UUID()
        generation = id
        status = .downloading(name, 0)
        transfer = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                try await backend.download(name, keeping: DictationLanguages([name])) { [weak self] percent in
                    guard let self, self.generation == id,
                          case let .downloading(_, last) = self.status else { return }
                    self.status = .downloading(name, min(100, max(last, percent)))
                }
                guard let self, self.generation == id else { return }
                self.status = .ready(name)
            } catch {
                guard let self, self.generation == id else { return }
                self.status = .failed(name)
            }
            self?.transfer = nil
        }
    }

    func cancel() {
        generation = UUID()
        transfer?.cancel()
        transfer = nil
        if case let .downloading(name, _) = status { status = .missing(name) }
    }
}

private struct NoDictationInput: DictationInput {
    func requestMicrophonePermission() async -> DictationPermissionStatus { .microphoneDenied }

    func startSession(
        locale _: Locale, isStillAuthorized _: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession {
        throw .permissionDenied
    }
}

struct DesktopSpeechInput: DictationInput {
    let model: OfflineSpeech
    let microphone: MacAudioInput
    let commands: DesktopVoiceCommands?

    func requestMicrophonePermission() async -> DictationPermissionStatus {
        await SpeechAnalyzerDictationBackend().requestMicrophonePermission()
    }

    func startSession(
        locale: Locale,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession {
        guard await isStillAuthorized(), !Task.isCancelled else { throw .cancelled }
        guard let language = locale.language.languageCode?.identifier, OfflineSpeech.supports(language)
        else { throw .unsupportedLocale }
        guard AVAudioApplication.shared.recordPermission == .granted else { throw .permissionDenied }
        do { try await model.prepare() } catch { throw .onDeviceAssetUnavailable }
        guard await isStillAuthorized(), !Task.isCancelled else { throw .cancelled }
        guard AVAudioApplication.shared.recordPermission == .granted else { throw .permissionDenied }
        return try DesktopSpeechSession(
            input: microphone, model: model, language: language, commands: commands, allowed: isStillAuthorized
        )
    }
}

private final class DesktopSpeechSession: DictationTranscribingSession {
    let events: AsyncStream<DictationStreamEvent>
    private let audio: DictationAudioEngineBox
    private let source: AsyncThrowingStream<[Float], any Error>.Continuation
    private let worker: Task<Void, Never>
    private let observer = NotificationTokenListBox()

    init(
        input: MacAudioInput,
        model: OfflineSpeech,
        language: String,
        commands: DesktopVoiceCommands?,
        allowed: @escaping @MainActor @Sendable () -> Bool
    ) throws(DictationBackendError) {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)
        else { throw .audioEngineFailed("Unsupported format") }
        let box = DictationAudioEngineBox(coordinator: nil)
        box.microphone = input
        audio = box
        let (stream, sink) = AsyncThrowingStream.makeStream(of: [Float].self, bufferingPolicy: .bufferingOldest(48))
        source = sink
        let (results, output) = AsyncStream.makeStream(of: DictationStreamEvent.self)
        events = results
        try box.start(targetFormat: format) { buffer in
            guard buffer.format == format, let samples = buffer.floatChannelData?[0], buffer.stride == 1 else {
                sink.finish(throwing: DictationBackendError.audioEngineFailed("Unexpected audio format"))
                return
            }
            let frames = Array(UnsafeBufferPointer(start: samples, count: Int(buffer.frameLength)))
            if case .dropped = sink.yield(frames) {
                sink.finish(throwing: DictationBackendError.audioEngineFailed("Speech input fell behind"))
            }
        }
        let token = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [weak box] notice in
            guard box?.owns(notice.object) == true else { return }
            sink.finish(throwing: DictationBackendError.audioEngineFailed("Microphone changed"))
        }
        observer.store([token])
        worker = Task {
            defer {
                box.stop()
                output.finish()
            }
            await DesktopPhrases.listen(
                stream,
                partials: commands == nil,
                allowed: {
                    guard AVAudioApplication.shared.recordPermission == .granted else { return false }
                    return allowed()
                },
                recognize: { samples in
                    guard let commands else {
                        let names = Array(input.names.prefix(OfflineSpeech.mostHints))
                        return try await model.recognize(samples, language: language, commands: names)
                    }
                    return try await commands.transcribe(samples) { audio, phrases in
                        guard await allowed(), AVAudioApplication.shared.recordPermission == .granted else {
                            throw DictationBackendError.permissionDenied
                        }
                        return try await model.recognize(audio, language: language, commands: phrases)
                    }
                },
                send: { event in output.yield(event) }
            )
        }
    }

    func finishGracefully() async {
        observer.clear()
        audio.stop()
        source.finish()
        await worker.value
    }

    func cancelImmediately() async {
        worker.cancel()
        observer.clear()
        audio.stop()
        source.finish()
    }

    deinit {
        worker.cancel()
        source.finish()
        audio.stop()
    }
}
