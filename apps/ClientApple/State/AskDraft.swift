import Foundation
import Observation

@MainActor
@Observable
final class AskDraft {
    enum Phase { case idle, preparing, listening, finishing }
    private(set) var phase = Phase.idle
    private(set) var missingLanguage: String?
    var text = ""
    private(set) var partial = ""
    private(set) var problem: LocalizedStringResource?
    private var recording: Task<Void, Never>?
    private var session: (any DictationTranscribingSession)?
    private var generation = UUID()

    var isRecording: Bool { recording != nil }

    func start(
        with backend: any DictationInput,
        locale: Locale,
        recoverAudio: Bool = false,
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
        problem = nil
        missingLanguage = nil
        let current: @MainActor @Sendable () -> Bool = { [weak self] in
            self?.keepRecording(id, while: allowed) == true
        }
        recording = Task { [weak self] in
            let permission = await backend.requestMicrophonePermission()
            guard let self, self.generation == id else { return }
            var didComplete = false
            defer {
                let failure = self.problem
                self.finish(id)
                if !didComplete { ended(failure) }
            }
            guard current() else { return }
            guard permission == .granted else {
                self.problem = DictationBackendError.permissionDenied.userMessage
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
                self.show(error)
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
                try? await Task.sleep(for: .milliseconds(600))
                continue
            }
            guard current() else {
                await voice.cancelImmediately()
                return
            }
            session = voice
            phase = .listening
            guard let interruption = await consume(voice, in: locale, transcript: transcript, while: current),
                  current() else { return }
            if interruption == .permissionLost { throw .permissionDenied }
            guard interruption == .audioUnavailable, let recover, attempts < 2, phase == .listening else {
                throw .analyzerFailed("")
            }
            attempts += 1
            partial = ""
            session = nil
            phase = .preparing
            recover()
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    private func keepRecording(_ id: UUID, while allowed: () -> Bool) -> Bool {
        guard generation == id, !Task.isCancelled else { return false }
        guard allowed() else {
            clear()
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
            switch event {
            case let .volatile(words): partial = transcript(words, false)
            case let .finalized(words):
                partial = ""
                let phrase = transcript(words, true)
                text += DictationLanguages.spaced(phrase, after: text.last, in: locale.identifier(.bcp47))
            case let .interrupted(reason):
                await voice.cancelImmediately()
                return reason
            }
        }
        return nil
    }

    private func show(_ error: DictationBackendError) {
        problem = error.userMessage
        if case let .needsDownload(name) = error { missingLanguage = name }
    }

    func stop() async {
        guard let session else {
            cancel()
            return
        }
        guard phase != .finishing else { return }
        phase = .finishing
        await session.finishGracefully()
    }

    func languageInstalled(_ name: String) {
        guard missingLanguage == name else { return }
        missingLanguage = nil
        problem = nil
    }

    func clear() {
        cancel()
        text = ""
        problem = nil
        missingLanguage = nil
    }

    func cancel() {
        let voice = session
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
