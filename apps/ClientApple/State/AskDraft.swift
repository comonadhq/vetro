import Foundation
import Observation

struct AskDraftRules: Sendable {
    var keepsWords = false
    var longestQuiet: Duration?
    var longestFinish: Duration?
    var clock: any Clock<Duration> = ContinuousClock()

    static func phone(_ clock: any Clock<Duration>) -> Self {
        Self(
            keepsWords: true,
            longestQuiet: VoiceTiming.longestQuiet,
            longestFinish: VoiceTiming.longestFinish,
            clock: clock
        )
    }
}

@MainActor
@Observable
final class AskDraft {
    enum Phase: CaseIterable, Sendable { case idle, preparing, listening, finishing }
    private(set) var phase = Phase.idle
    var text = ""
    private(set) var partial = ""
    private(set) var failure: DictationBackendError?
    private var recording: Task<Void, Never>?
    private var session: (any DictationTranscribingSession)?
    private var generation = UUID()
    private var rules = AskDraftRules()
    private var end: DictationCancellationReason?
    private var quiet: Task<Void, Never>?
    private var language = ""
    @ObservationIgnored var reopenPause = Duration.milliseconds(300)
    @ObservationIgnored var retryPause = Duration.milliseconds(600)

    var isRecording: Bool { recording != nil }
    var problem: LocalizedStringResource? { failure?.userMessage }
    var missingLanguage: String? {
        if case let .needsDownload(name) = failure { name } else { nil }
    }

    func start(
        with backend: any DictationInput,
        locale: Locale,
        recoverAudio: Bool = false,
        rules: AskDraftRules = AskDraftRules(),
        restarting: @escaping @MainActor () -> Void = {},
        completed: @escaping @MainActor () -> Void = {},
        ended: @escaping @MainActor (LocalizedStringResource?) -> Void = { _ in },
        transcript: @escaping @MainActor (String, Bool) -> String = { words, _ in words },
        while allowed: @escaping @MainActor @Sendable () -> Bool
    ) {
        guard !isRecording, allowed() else { return }
        let id = UUID()
        let original = text
        generation = id
        phase = .preparing
        failure = nil
        end = nil
        self.rules = rules
        language = locale.identifier(.bcp47)
        let current: @MainActor @Sendable () -> Bool = { [weak self] in
            self?.keepRecording(id, while: allowed) == true
        }
        recording = Task { [weak self] in
            let permission = await backend.requestMicrophonePermission()
            guard let self, self.generation == id else { return }
            var didComplete = false
            defer {
                let problem = self.problem
                self.finish(id)
                if !didComplete { ended(problem) }
            }
            guard current() else { return }
            guard permission == .granted else {
                self.failure = permission == .left ? nil : .permissionDenied
                return
            }
            do throws(DictationBackendError) {
                try await self.listen(
                    with: backend,
                    locale: locale,
                    recover: recoverAudio ? restarting : nil,
                    transcript: transcript,
                    while: current
                )
                if current(), self.phase == .finishing {
                    didComplete = true
                    self.finish(id)
                    completed()
                }
            } catch {
                guard current() else { return }
                if error == .permissionDenied { self.text = original }
                self.failure = error
            }
        }
    }

    private func listen(
        with backend: any DictationInput,
        locale: Locale,
        recover: (@MainActor () -> Void)?,
        transcript: @MainActor (String, Bool) -> String,
        while current: @escaping @MainActor @Sendable () -> Bool
    ) async throws(DictationBackendError) {
        var attempts = 0
        while current() {
            let voice: any DictationTranscribingSession
            do throws(DictationBackendError) {
                voice = try await backend.startSession(locale: locale, isStillAuthorized: current)
            } catch {
                guard case .audioEngineFailed = error, attempts == 1, current() else { throw error }
                attempts += 1
                try? await Task.sleep(for: retryPause)
                continue
            }
            guard current() else {
                await voice.cancelImmediately()
                return
            }
            session = voice
            phase = .listening
            waitForQuiet()
            guard let interruption = await consume(voice, in: locale, transcript: transcript, while: current),
                  current() else { return }
            if interruption == .permissionLost { throw .permissionDenied }
            if interruption.keepsLastWords { throw .ended(interruption) }
            guard interruption == .audioUnavailable, let recover, attempts < 2, phase == .listening else {
                throw .analyzerFailed("")
            }
            attempts += 1
            partial = ""
            session = nil
            phase = .preparing
            recover()
            try? await Task.sleep(for: reopenPause)
        }
    }

    private func waitForQuiet() {
        quiet?.cancel()
        guard let limit = rules.longestQuiet else { return }
        quiet = Task { [weak self, clock = rules.clock, id = generation] in
            guard await (try? clock.sleep(for: limit)) != nil, let self, self.generation == id else { return }
            self.quiet = nil
            await self.finish(because: .quiet)
        }
    }

    private func keepRecording(_ id: UUID, while allowed: () -> Bool) -> Bool {
        guard generation == id, !Task.isCancelled else { return false }
        guard allowed() else {
            if rules.keepsWords { close() } else { clear() }
            return false
        }
        return true
    }

    private func consume(
        _ voice: any DictationTranscribingSession,
        in locale: Locale,
        transcript: @MainActor (String, Bool) -> String,
        while current: @MainActor () -> Bool
    ) async -> DictationCancellationReason? {
        for await event in voice.events {
            guard current() else { return .permissionLost }
            if phase == .listening { waitForQuiet() }
            switch event {
            case let .volatile(words): partial = transcript(words, false)
            case let .finalized(words):
                partial = ""
                let phrase = transcript(words, true)
                text += DictationLanguages.spaced(phrase, after: text.last, in: locale.identifier(.bcp47))
            case let .interrupted(reason):
                guard reason.keepsLastWords else {
                    await voice.cancelImmediately()
                    return reason
                }
                Task { await finish(because: reason) }
            }
        }
        return end
    }

    func stop() async {
        await finish(because: nil)
    }

    private func finish(because reason: DictationCancellationReason?) async {
        guard let session else {
            cancel()
            return
        }
        guard phase != .finishing else { return }
        end = reason
        phase = .finishing
        quiet?.cancel()
        let limit = rules.longestFinish.map(limitTheFinish)
        await session.finishGracefully()
        limit?.cancel()
    }

    private func limitTheFinish(_ limit: Duration) -> Task<Void, Never> {
        Task { [weak self, clock = rules.clock, id = generation] in
            guard await (try? clock.sleep(for: limit)) != nil, let self, self.generation == id else { return }
            self.close()
            self.failure = .ended(.lateWords)
        }
    }

    func languageInstalled(_ name: String) {
        guard missingLanguage == name else { return }
        failure = nil
    }

    func clear() {
        cancel()
        text = ""
        failure = nil
    }

    var lastWordsReason: DictationCancellationReason? {
        end.flatMap { phase == .finishing && $0.keepsLastWords ? $0 : nil }
    }

    func close(because reason: DictationCancellationReason? = nil) {
        if isRecording, let reason {
            failure = .ended(lastWordsReason ?? reason)
        }
        if !partial.isEmpty {
            text += DictationLanguages.spaced(partial, after: text.last, in: language)
        }
        cancel()
    }

    var shownPartial: String {
        DictationLanguages.spaced(partial, after: text.last, in: language)
    }

    func cancel() {
        let voice = session
        quiet?.cancel()
        recording?.cancel()
        finish(generation)
        if let voice { Task { await voice.cancelImmediately() } }
    }

    private func finish(_ id: UUID) {
        guard generation == id else { return }
        generation = UUID()
        partial = ""
        phase = .idle
        session = nil
        recording = nil
    }
}
