import AVFoundation
import CoreProtocol
import Foundation
import Speech

enum EarEvent: Equatable, Sendable {
    case words(HeardWords)
    case ended(DictationCancellationReason)
}

protocol OpenEar: Sendable {
    var events: AsyncStream<EarEvent> { get }
    func cut(to sentence: UInt32) async
    func drop(to sentence: UInt32) async
    func finish() async
    func close() async
}

protocol EarOpening: Sendable {
    func open(
        _ language: String,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any OpenEar
}

struct LongEar: EarOpening {
    var coordinator: any DictationRecordingLease = ClientAudioSessionCoordinator.shared

    func open(
        _ language: String,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any OpenEar {
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw .unsupportedLocale
        }
        let transcriber = DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
            throw .needsDownload(locale.identifier(.bcp47))
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw .audioEngineFailed("No compatible on-device audio format.")
        }
        let box = DictationAudioEngineBox(coordinator: coordinator)
        let ear = LongEarSession(transcriber: transcriber, language: language) { box.stop() }
        do {
            try await ear.start(format)
            let opened: Result<Void, DictationBackendError> = await MainActor.run {
                guard !Task.isCancelled, isStillAuthorized() else {
                    return .failure(.cancelled)
                }
                do throws(DictationBackendError) {
                    try box.start(targetFormat: format) { ear.hear($0) }
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }
            try opened.get()
        } catch let error as DictationBackendError {
            await ear.close()
            throw error
        } catch {
            await ear.close()
            throw .analyzerFailed(error.localizedDescription)
        }
        await ear.watch(MicrophoneWatch(box) { reason in Task { await ear.lose(reason) } })
        return ear
    }
}

private struct EarSound: Sendable {
    let input: AnalyzerInput
    let loudness: Double
    let seconds: TimeInterval
}

actor LongEarSession: OpenEar {
    let events: AsyncStream<EarEvent>
    private let news: AsyncStream<EarEvent>.Continuation
    private let sound: AsyncStream<EarSound>.Continuation
    private let sounds: AsyncStream<EarSound>
    private let transcriber: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private let closeMicrophone: @Sendable () -> Void
    private var microphoneWatch: MicrophoneWatch?
    private var pauses = EarPauses()
    private var sentences: EarSentences
    private var heardUntil: TimeInterval = 0
    private var liveUntil: TimeInterval = 0
    private var closedUntil: TimeInterval = 0
    private var results: Task<Void, Never>?
    private var feed: Task<Void, Never>?
    private var isOpen = true
    private var isClosingWords = false

    init(
        transcriber: DictationTranscriber,
        language: String,
        closeMicrophone: @escaping @Sendable () -> Void
    ) {
        self.transcriber = transcriber
        self.closeMicrophone = closeMicrophone
        analyzer = SpeechAnalyzer(modules: [transcriber])
        sentences = EarSentences(language: language)
        (events, news) = AsyncStream.makeStream()
        (sounds, sound) = AsyncStream.makeStream()
    }

    func start(_ format: AVAudioFormat) async throws {
        let (inputs, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
        try await analyzer.prepareToAnalyze(in: format)
        try await analyzer.start(inputSequence: inputs)
        results = Task { await self.readResults() }
        feed = Task { [sounds] in
            for await sound in sounds {
                input.yield(sound.input)
                self.hear(sound)
            }
            input.finish()
        }
    }

    nonisolated func hear(_ buffer: AVAudioPCMBuffer) {
        sound.yield(EarSound(
            input: AnalyzerInput(buffer: buffer),
            loudness: buffer.loudness,
            seconds: Double(buffer.frameLength) / buffer.format.sampleRate
        ))
    }

    func watch(_ watch: MicrophoneWatch) {
        microphoneWatch = watch
    }

    func cut(to sentence: UInt32) {
        guard isOpen else {
            return
        }
        tell(sentences.cut(to: sentence, at: heardUntil, inAPause: pauses.isQuiet))
        closeWordsInAPause()
    }

    func drop(to sentence: UInt32) {
        guard isOpen else {
            return
        }
        sentences.drop(to: sentence, at: heardUntil, inAPause: pauses.isQuiet)
        closeWordsInAPause()
    }

    func finish() async {
        guard isOpen else {
            return
        }
        isOpen = false
        stopMicrophone()
        await feed?.value
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        await results?.value
        tell(sentences.finish())
        news.finish()
    }

    func close() async {
        isOpen = false
        stopMicrophone()
        results?.cancel()
        news.finish()
        await analyzer.cancelAndFinishNow()
    }

    func lose(_ reason: DictationCancellationReason) async {
        guard isOpen else {
            return
        }
        isOpen = false
        stopMicrophone()
        if reason.keepsLastWords {
            await feed?.value
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
            await results?.value
            tell(sentences.finish())
        }
        news.yield(.ended(reason))
        news.finish()
        await analyzer.cancelAndFinishNow()
    }

    private func hear(_ sound: EarSound) {
        heardUntil += sound.seconds
        pauses.hear(loudness: sound.loudness, until: heardUntil)
        closeWordsInAPause()
    }

    private func readResults() async {
        do {
            for try await result in transcriber.results {
                guard !Task.isCancelled else {
                    return
                }
                let heard = EarResult(
                    start: result.range.start.seconds,
                    end: result.range.end.seconds,
                    text: String(result.text.characters),
                    isFinal: result.isFinal
                )
                let before = sentences.newest
                liveUntil = heard.isFinal ? liveUntil : heard.end
                tell(sentences.hear(heard))
                if sentences.newest != before { pauses.textChanged(at: sentences.newest.isEmpty ? nil : heardUntil) }
                closeWordsInAPause()
            }
        } catch {
            await lose(.audioUnavailable)
        }
    }

    private func closeWordsInAPause() {
        guard isOpen, !isClosingWords, pauses.isQuiet, sentences.isWaitingForAFinalResult,
              liveUntil > closedUntil else {
            return
        }
        (isClosingWords, closedUntil) = (true, heardUntil)
        Task {
            try? await analyzer.finalize(through: nil)
            isClosingWords = false
            closeWordsInAPause()
        }
    }

    private func stopMicrophone() {
        microphoneWatch?.stop()
        closeMicrophone()
        sound.finish()
    }

    private func tell(_ words: [HeardWords]) {
        for word in words {
            news.yield(.words(word))
        }
    }
}

private extension AVAudioPCMBuffer {
    var loudness: Double {
        let count = Int(frameLength)
        guard count > 0 else {
            return 0
        }
        var sum = 0.0
        if let samples = int16ChannelData?[0] {
            for index in 0 ..< count {
                let value = Double(samples[index * stride]) / 32768
                sum += value * value
            }
        } else if let samples = floatChannelData?[0] {
            for index in 0 ..< count {
                let value = Double(samples[index * stride])
                sum += value * value
            }
        }
        return (sum / Double(count)).squareRoot()
    }
}
