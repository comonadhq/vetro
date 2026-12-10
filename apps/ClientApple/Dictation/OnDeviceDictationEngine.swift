import AVFoundation
import Foundation
import Speech
import Synchronization

enum DictationPermissionStatus: Equatable, Sendable {
    case granted
    case microphoneDenied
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
    case onDeviceAssetUnavailable
    case audioEngineFailed(String)
    case analyzerFailed(String)

    var userMessage: LocalizedStringResource {
        switch self {
        case .cancelled:
            ""
        case .permissionDenied:
            "Microphone access is required for on-device dictation."
        case .unsupportedLocale:
            "On-device dictation is unavailable for the current language."
        case .onDeviceAssetUnavailable:
            "On-device speech model is unavailable. Cloud fallback is disabled."
        case let .audioEngineFailed(detail):
            "Dictation audio failed: \(detail)"
        case let .analyzerFailed(detail):
            "On-device dictation failed: \(detail)"
        }
    }
}

protocol DictationTranscribingSession: Sendable {
    var events: AsyncStream<DictationStreamEvent> { get }
    func finishGracefully() async
    func cancelImmediately() async
}

protocol OnDeviceDictationBackend: Sendable {
    func requestMicrophonePermission() async -> DictationPermissionStatus
    func startSession(
        locale: Locale,
        isStillAuthorized: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) -> any DictationTranscribingSession
}

private final class OneShotDictationAudioBox: @unchecked Sendable {
    private let lock = Mutex(())
    private var buffer: AVAudioBuffer?

    init(_ buffer: AVAudioBuffer) {
        self.buffer = buffer
    }

    func take() -> AVAudioBuffer? {
        lock.withLock { _ in
            let current = buffer
            buffer = nil
            return current
        }
    }
}

private final class PCMToAnalyzerConverter: @unchecked Sendable {
    private let lock = Mutex(())
    private let inputFormat: AVAudioFormat
    private let targetFormat: AVAudioFormat
    private let converter: AVAudioConverter?

    init(inputFormat: AVAudioFormat, targetFormat: AVAudioFormat) {
        self.inputFormat = inputFormat
        self.targetFormat = targetFormat
        converter = inputFormat == targetFormat ? nil : AVAudioConverter(from: inputFormat, to: targetFormat)
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> AnalyzerInput? {
        guard buffer.frameLength > 0 else {
            return nil
        }
        return lock.withLock { _ in
            guard let converter else {
                return Self.copyPCMBuffer(buffer).map { AnalyzerInput(buffer: $0) }
            }
            let ratio = targetFormat.sampleRate / max(1, inputFormat.sampleRate)
            let capacity = max(AVAudioFrameCount(1), AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 16)
            guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else {
                return nil
            }
            let supply = OneShotDictationAudioBox(buffer)
            var convertError: NSError?
            let status = converter.convert(to: output, error: &convertError) { _, outStatus in
                guard let next = supply.take() else {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                outStatus.pointee = .haveData
                return next
            }
            guard convertError == nil, status != .error, output.frameLength > 0 else {
                return nil
            }
            return AnalyzerInput(buffer: output)
        }
    }

    private static func copyPCMBuffer(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: source.format, frameCapacity: source.frameLength) else {
            return nil
        }
        copy.frameLength = source.frameLength
        let sourceBuffers = UnsafeMutableAudioBufferListPointer(source.mutableAudioBufferList)
        let copyBuffers = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard sourceBuffers.count == copyBuffers.count else {
            return nil
        }
        for index in 0 ..< sourceBuffers.count {
            guard let srcData = sourceBuffers[index].mData, let dstData = copyBuffers[index].mData else {
                return nil
            }
            let bytes = min(Int(sourceBuffers[index].mDataByteSize), Int(copyBuffers[index].mDataByteSize))
            dstData.copyMemory(from: srcData, byteCount: bytes)
        }
        return copy
    }
}

private final class DictationAudioEngineBox: @unchecked Sendable {
    private let coordinator: ClientAudioSessionCoordinator
    private let lock = Mutex(())
    private var engine: AVAudioEngine?
    private var hasTap = false
    private var recordingLeaseID: UUID?

    init(coordinator: ClientAudioSessionCoordinator = .shared) {
        self.coordinator = coordinator
    }

    func start(
        targetFormat: AVAudioFormat,
        inputContinuation: AsyncStream<AnalyzerInput>.Continuation
    ) throws(DictationBackendError) {
        let leaseID: UUID
        do {
            leaseID = try coordinator.acquireRecordingLease()
        } catch {
            throw .audioEngineFailed(error.localizedDescription)
        }
        lock.withLock { _ in recordingLeaseID = leaseID }

        let newEngine = AVAudioEngine()
        let inputNode = newEngine.inputNode
        let tapFormat = inputNode.outputFormat(forBus: 0)
        guard tapFormat.sampleRate > 0, tapFormat.channelCount > 0 else {
            releaseRecordingSession()
            throw .audioEngineFailed("Microphone input format is unavailable.")
        }
        let converter = PCMToAnalyzerConverter(inputFormat: tapFormat, targetFormat: targetFormat)
        inputNode.installTap(onBus: 0, bufferSize: 2048, format: tapFormat) { buffer, _ in
            guard let input = converter.convert(buffer) else {
                return
            }
            inputContinuation.yield(input)
        }
        newEngine.prepare()
        do {
            try newEngine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            releaseRecordingSession()
            throw .audioEngineFailed(error.localizedDescription)
        }
        lock.withLock { _ in
            engine = newEngine
            hasTap = true
        }
    }

    func stop() {
        let result: (engine: AVAudioEngine?, leaseID: UUID?) = lock.withLock { _ in
            let current = engine
            if hasTap {
                current?.inputNode.removeTap(onBus: 0)
                hasTap = false
            }
            engine = nil
            let currentLease = recordingLeaseID
            recordingLeaseID = nil
            return (current, currentLease)
        }
        result.engine?.stop()
        if let leaseID = result.leaseID {
            coordinator.releaseRecordingLease(leaseID)
        }
    }

    private func releaseRecordingSession() {
        let currentLease = lock.withLock { _ -> UUID? in
            let current = recordingLeaseID
            recordingLeaseID = nil
            return current
        }
        if let currentLease {
            coordinator.releaseRecordingLease(currentLease)
        }
    }
}

private final class NotificationTokenListBox: @unchecked Sendable {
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
    private let observerBox = NotificationTokenListBox()
    private let stateLock = Mutex(())
    private var isEnded = false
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
        installAudioSessionObservers()
        resultsTask = Task { [weak self] in
            await self?.consumeResults(from: transcriber)
        }
    }

    func finishGracefully() async {
        let shouldFinish = stateLock.withLock { _ -> Bool in
            guard !isEnded else { return false }
            isEnded = true
            return true
        }
        guard shouldFinish else {
            return
        }
        observerBox.clear()
        audioBox.stop()
        inputContinuation.finish()
        try? await analyzer.finalizeAndFinishThroughEndOfInput()
        let task = stateLock.withLock { _ in resultsTask }
        await task?.value
        outputContinuation.finish()
    }

    func cancelImmediately() async {
        let shouldCancel = stateLock.withLock { _ -> Bool in
            guard !isEnded else { return false }
            isEnded = true
            return true
        }
        guard shouldCancel else {
            return
        }
        observerBox.clear()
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
            let ended = stateLock.withLock { _ in isEnded }
            if !ended {
                outputContinuation.yield(.interrupted(.audioUnavailable))
            }
        }
        outputContinuation.finish()
    }

    private func installAudioSessionObservers() {
        let center = NotificationCenter.default
        let interruptToken = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: nil
        ) { [weak self] notification in
            let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard rawType == AVAudioSession.InterruptionType.began.rawValue else {
                return
            }
            self?.handleSystemInterruption(.audioUnavailable)
        }
        let resetToken = center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.handleSystemInterruption(.audioUnavailable)
        }
        observerBox.store([interruptToken, resetToken])
    }

    private func handleSystemInterruption(_ reason: DictationCancellationReason) {
        let active = stateLock.withLock { _ in !isEnded }
        guard active else {
            return
        }
        outputContinuation.yield(.interrupted(reason))
        Task { [weak self] in
            await self?.cancelImmediately()
        }
    }
}

struct SpeechAnalyzerDictationBackend: OnDeviceDictationBackend {
    private let audioSessionCoordinator: ClientAudioSessionCoordinator

    init(audioSessionCoordinator: ClientAudioSessionCoordinator = .shared) {
        self.audioSessionCoordinator = audioSessionCoordinator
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
        try await ensureOnDeviceAssetsInstalled(for: transcriber, locale: supportedLocale)
        try await requireAuthorized(isStillAuthorized)

        guard let analyzerFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw .audioEngineFailed("No compatible on-device audio format.")
        }
        try await requireAuthorized(isStillAuthorized)

        let (inputStream, inputContinuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let audioBox = DictationAudioEngineBox(coordinator: audioSessionCoordinator)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        do {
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

    private func ensureOnDeviceAssetsInstalled(
        for transcriber: DictationTranscriber,
        locale: Locale
    ) async throws(DictationBackendError) {
        let reserved = await AssetInventory.reservedLocales
        if !reserved.contains(locale) {
            _ = try? await AssetInventory.reserve(locale: locale)
        }

        let status = await AssetInventory.status(forModules: [transcriber])
        switch status {
        case .installed:
            break
        case .supported, .downloading:
            do {
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    try await request.downloadAndInstall()
                }
            } catch {
                throw .onDeviceAssetUnavailable
            }
            guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
                throw .onDeviceAssetUnavailable
            }
        case .unsupported:
            throw .onDeviceAssetUnavailable
        @unknown default:
            throw .onDeviceAssetUnavailable
        }
    }
}
