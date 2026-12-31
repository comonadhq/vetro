import AVFoundation
import Foundation
import Speech
import Synchronization

enum DictationPermissionStatus: Equatable, Sendable {
    case granted
    case microphoneDenied
    case left
}

enum DictationStreamEvent: Equatable, Sendable {
    case volatile(String)
    case finalized(String)
    case interrupted(DictationCancellationReason)
}

enum DictationBackendError: Error, Equatable, Sendable {
    case cancelled
    case permissionDenied
    case unsupportedLocale
    case needsDownload(String)
    case onDeviceAssetUnavailable
    case audioEngineFailed(String)
    case analyzerFailed(String)
    case ended(DictationCancellationReason)

    var userMessage: LocalizedStringResource {
        #if os(macOS)
            macMessage
        #else
            switch self {
            case .cancelled:
                ""
            case .permissionDenied:
                "Vetro can’t hear you. Allow Microphone in Settings."
            case .unsupportedLocale:
                "Dictation does not know your language. Choose one in Settings, Keyboard & Trackpad."
            case let .needsDownload(name):
                "\(DictationLanguages.title(of: name)) did not download. Check the network and try again."
            case .onDeviceAssetUnavailable:
                "Dictation is not ready on this device. Connect to Wi-Fi, then try again later."
            case .audioEngineFailed:
                "This device could not use the microphone. Close other apps that record, then try again."
            case .analyzerFailed:
                "Dictation stopped. Tap the microphone to start again."
            case let .ended(reason):
                reason.sentence
            }
        #endif
    }
}

protocol DictationTranscribingSession: Sendable {
    var events: AsyncStream<DictationStreamEvent> { get }
    func finishGracefully() async
    func cancelImmediately() async
}

protocol DictationInput: Sendable {
    func requestMicrophonePermission() async -> DictationPermissionStatus
    func startSession(
        locale: Locale,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession
}

protocol OnDeviceDictationBackend: DictationInput {
    var isMicrophoneUndecided: Bool { get }
    func catalog() async -> DictationCatalog
    func download(
        _ name: String,
        keeping chosen: DictationLanguages,
        onProgress: @escaping @MainActor @Sendable (Int) -> Void
    ) async throws(DictationBackendError)
    func release(_ name: String) async
}

final class NotificationTokenListBox: @unchecked Sendable {
    private let lock = Mutex(())
    private var tokens: [NSObjectProtocol] = []

    func store(_ newTokens: [NSObjectProtocol]) {
        let previous: [NSObjectProtocol] = lock.withLock { _ in
            let old = tokens
            tokens = newTokens
            return old
        }
        for token in previous {
            NotificationCenter.default.removeObserver(token)
        }
    }

    func clear() {
        store([])
    }

    deinit {
        clear()
    }
}

private final class SpeechAnalyzerDictationSession: DictationTranscribingSession, @unchecked Sendable {
    let events: AsyncStream<DictationStreamEvent>
    private let outputContinuation: AsyncStream<DictationStreamEvent>.Continuation
    private let inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private let audioBox: DictationAudioEngineBox
    private var watch: MicrophoneWatch?
    private let stateLock = Mutex(())
    private enum Stage { case live, finishing, ended }
    private var stage = Stage.live
    private var resultsTask: Task<Void, Never>?

    init(
        transcriber: DictationTranscriber,
        analyzer: SpeechAnalyzer,
        audioBox: DictationAudioEngineBox,
        inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    ) {
        self.analyzer = analyzer
        self.audioBox = audioBox
        self.inputContinuation = inputContinuation
        let (stream, continuation) = AsyncStream.makeStream(of: DictationStreamEvent.self)
        events = stream
        outputContinuation = continuation
        watch = MicrophoneWatch(audioBox) { [weak self] reason in
            self?.microphoneEnded(reason)
        }
        resultsTask = Task { [weak self] in
            await self?.consumeResults(from: transcriber)
        }
    }

    func finishGracefully() async {
        let shouldFinish = stateLock.withLock { _ -> Bool in
            guard stage == .live else { return false }
            stage = .finishing
            return true
        }
        guard shouldFinish else {
            return
        }
        watch?.stop()
        audioBox.stop()
        inputContinuation.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        let task = stateLock.withLock { _ in resultsTask }
        await task?.value
        outputContinuation.finish()
    }

    func cancelImmediately() async {
        let shouldCancel = stateLock.withLock { _ -> Bool in
            guard stage != .ended else { return false }
            stage = .ended
            return true
        }
        guard shouldCancel else {
            return
        }
        watch?.stop()
        audioBox.stop()
        inputContinuation.finish()
        let task = stateLock.withLock { _ -> Task<Void, Never>? in
            let current = resultsTask
            resultsTask = nil
            return current
        }
        task?.cancel()
        await analyzer.cancelAndFinishNow()
        outputContinuation.finish()
    }

    private func consumeResults(from transcriber: DictationTranscriber) async {
        do {
            for try await result in transcriber.results {
                guard !Task.isCancelled else {
                    return
                }
                guard AVAudioApplication.shared.recordPermission == .granted else {
                    outputContinuation.yield(.interrupted(.permissionLost))
                    await cancelImmediately()
                    return
                }
                let text = String(result.text.characters)
                if result.isFinal {
                    outputContinuation.yield(.finalized(text))
                } else {
                    outputContinuation.yield(.volatile(text))
                }
            }
        } catch {
            let isLive = stateLock.withLock { _ in stage == .live }
            if isLive {
                outputContinuation.yield(.interrupted(.audioUnavailable))
            }
        }
        outputContinuation.finish()
    }

    private func microphoneEnded(_ reason: DictationCancellationReason) {
        let isLive = stateLock.withLock { _ in stage == .live }
        guard isLive else {
            return
        }
        outputContinuation.yield(.interrupted(reason))
        Task { [weak self] in
            if reason.keepsLastWords {
                self?.audioBox.stop()
            } else {
                await self?.cancelImmediately()
            }
        }
    }
}

struct SpeechAnalyzerDictationBackend: OnDeviceDictationBackend {
    private let audioSessionCoordinator: (any DictationRecordingLease)?

    #if os(macOS)
        private let microphone: MacAudioInput?
        init(microphone: MacAudioInput? = nil) {
            self.microphone = microphone
            audioSessionCoordinator = nil
        }
    #else

        init(audioSessionCoordinator: ClientAudioSessionCoordinator = .shared) {
            self.audioSessionCoordinator = audioSessionCoordinator
        }
    #endif

    var isMicrophoneUndecided: Bool {
        AVAudioApplication.shared.recordPermission == .undetermined
    }

    func requestMicrophonePermission() async -> DictationPermissionStatus {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return .granted
        case .denied:
            return .microphoneDenied
        case .undetermined:
            let granted = await AVAudioApplication.requestRecordPermission()
            return granted ? .granted : .microphoneDenied
        @unknown default:
            return .microphoneDenied
        }
    }

    #if os(macOS)
        private func setHints(on analyzer: SpeechAnalyzer) async throws {
            guard let microphone, !microphone.hints.isEmpty else { return }
            let context = AnalysisContext()
            context.contextualStrings[.general] = microphone.hints
            try await analyzer.setContext(context)
        }
    #endif

    func startSession(
        locale: Locale,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession {
        try await requireAuthorized(isStillAuthorized)
        guard await requestMicrophonePermission() == .granted else {
            throw .permissionDenied
        }
        try await requireAuthorized(isStillAuthorized)
        guard let supportedLocale = await DictationTranscriber.supportedLocale(equivalentTo: locale) else {
            throw .unsupportedLocale
        }
        let transcriber = DictationTranscriber(locale: supportedLocale, preset: .progressiveShortDictation)
        try await requireInstalled(transcriber, locale: supportedLocale)
        try await requireAuthorized(isStillAuthorized)

        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw .audioEngineFailed("No compatible on-device audio format.")
        }
        try await requireAuthorized(isStillAuthorized)

        let (inputStream, inputContinuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let audioBox = DictationAudioEngineBox(coordinator: audioSessionCoordinator)
        #if os(macOS)
            audioBox.microphone = microphone
        #endif
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        do {
            #if os(macOS)
                try await setHints(on: analyzer)
            #endif
            try await analyzer.prepareToAnalyze(in: analyzerFormat)
            let openOutcome: Result<Void, DictationBackendError> = await MainActor.run {
                guard !Task.isCancelled, isStillAuthorized() else {
                    return .failure(.cancelled)
                }
                do throws(DictationBackendError) {
                    try audioBox.start(targetFormat: analyzerFormat, inputContinuation: inputContinuation)
                    return .success(())
                } catch {
                    return .failure(error)
                }
            }
            try openOutcome.get()
            try await analyzer.start(inputSequence: inputStream)
            try await requireAuthorized(isStillAuthorized)
        } catch let backendError as DictationBackendError {
            audioBox.stop()
            inputContinuation.finish()
            await analyzer.cancelAndFinishNow()
            throw backendError
        } catch {
            audioBox.stop()
            inputContinuation.finish()
            await analyzer.cancelAndFinishNow()
            throw .analyzerFailed(error.localizedDescription)
        }

        return SpeechAnalyzerDictationSession(
            transcriber: transcriber,
            analyzer: analyzer,
            audioBox: audioBox,
            inputContinuation: inputContinuation
        )
    }

    private func requireAuthorized(
        _ isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) {
        let authorized = await MainActor.run {
            !Task.isCancelled && isStillAuthorized()
        }
        guard authorized else {
            throw .cancelled
        }
    }
}
