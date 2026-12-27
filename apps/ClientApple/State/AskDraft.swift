import Foundation
import Observation

@MainActor
@Observable
final class AskDraft {
    var text = ""
    private(set) var partial = ""
    private(set) var problem: LocalizedStringResource?
    private var recording: Task<Void, Never>?
    private var session: (any DictationTranscribingSession)?
    private var generation = UUID()

    var isRecording: Bool { recording != nil }

    func start(
        with backend: any OnDeviceDictationBackend,
        locale: Locale,
        while allowed: @escaping @MainActor @Sendable () -> Bool
    ) {
        guard !isRecording, allowed() else { return }
        let id = UUID()
        generation = id
        problem = nil
        let current: @MainActor @Sendable () -> Bool = { [weak self] in
            self?.generation == id && allowed() && !Task.isCancelled
        }
        recording = Task { [weak self] in
            let permission = await backend.requestMicrophonePermission()
            guard let self, self.generation == id else { return }
            defer { self.finish(id) }
            guard current() else { return }
            guard permission == .granted else {
                self.problem = DictationBackendError.permissionDenied.userMessage
                return
            }
            do throws(DictationBackendError) {
                let voice = try await backend.startSession(locale: locale, isStillAuthorized: current)
                guard current() else {
                    await voice.cancelImmediately()
                    return
                }
                self.session = voice
                for await event in voice.events {
                    guard current() else {
                        await voice.cancelImmediately()
                        return
                    }
                    switch event {
                    case let .volatile(words):
                        self.partial = words
                    case let .finalized(words):
                        self.partial = ""
                        self.text = [self.text, words].filter { !$0.isEmpty }.joined(separator: " ")
                    case .interrupted:
                        await voice.cancelImmediately()
                        return
                    }
                }
            } catch {
                if current() { self.problem = error.userMessage }
            }
        }
    }

    func stop() async {
        guard let session else {
            cancel()
            return
        }
        await session.finishGracefully()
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
        session = nil
        recording = nil
    }
}
