import AccessibilityReader
import AVFAudio
import Commander
import Foundation
import Observation

protocol VoiceprintStore: Sendable {
    func load() -> VoiceprintProfile?
    func save(_ profile: VoiceprintProfile) throws
    func delete() throws
}

enum VoiceprintStoreError: Error, Equatable {
    case encodingFailed
}

final class InMemoryVoiceprintStore: VoiceprintStore, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: VoiceprintProfile?

    init(initial: VoiceprintProfile? = nil) {
        stored = initial
    }

    func load() -> VoiceprintProfile? {
        lock.withLock { stored }
    }

    func save(_ profile: VoiceprintProfile) throws {
        lock.withLock { stored = profile }
    }

    func delete() throws {
        lock.withLock { stored = nil }
    }
}

struct DataProtectionVoiceprintStore: VoiceprintStore {
    private static let service = "uk.co.comonad.vetro.host.voiceprint"
    private static let account = "owner"

    private let backend: SystemKeychainRecordBackend

    init(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        backend: SystemKeychainRecordBackend? = nil
    ) {
        self.backend = backend ?? SystemKeychainRecordBackend(environment: environment)
    }

    func load() -> VoiceprintProfile? {
        guard let data = try? backend.readDataProtection(service: Self.service, account: Self.account) else {
            return nil
        }
        return try? JSONDecoder().decode(VoiceprintProfile.self, from: data)
    }

    func save(_ profile: VoiceprintProfile) throws {
        guard let data = try? JSONEncoder().encode(profile) else {
            throw VoiceprintStoreError.encodingFailed
        }
        try backend.writeDataProtection(data, service: Self.service, account: Self.account)
    }

    func delete() throws {
        try backend.deleteDataProtection(service: Self.service, account: Self.account)
    }
}

@MainActor
@Observable
final class DesktopVoiceprint {
    enum EnrollmentState: Equatable {
        case idle
        case enrolling(step: Int, total: Int, prompt: String, error: String?)
    }

    typealias LiveCapture = @MainActor (
        _ deviceUID: String,
        _ echo: Bool,
        _ isStillAllowed: @escaping @MainActor @Sendable () -> Bool
    ) async throws -> (samples: [Float], sampleRate: Double)

    private static let enabledKey = "uk.co.comonad.vetro.host.voiceprint.enabled"

    private let defaults: UserDefaults?
    private let store: any VoiceprintStore
    private var profile: VoiceprintProfile?
    private var enrollment = VoiceprintEnrollment()
    private var captureTask: Task<Void, Never>?
    private var enrollmentGeneration: UInt64 = 0
    private(set) var isEnabled: Bool
    private(set) var isCapturingLine = false
    private(set) var enrollmentState = EnrollmentState.idle
    private(set) var lastVerification: VoiceprintVerification?
    var failure: String?
    var captureLineAudio: LiveCapture = DesktopVoiceprint.recordLiveLine
    @ObservationIgnored var judge = VoiceprintVerifier.verify(samples:sampleRate:against:)

    var isEnrolled: Bool { profile != nil }

    init(defaults: UserDefaults?, store: (any VoiceprintStore)? = nil) {
        self.defaults = defaults
        let chosenStore = store ?? (defaults == nil ? InMemoryVoiceprintStore() : DataProtectionVoiceprintStore())
        self.store = chosenStore
        let loaded = chosenStore.load()
        profile = loaded
        let savedEnabled = defaults?.bool(forKey: Self.enabledKey) ?? false
        isEnabled = savedEnabled
        if savedEnabled, loaded == nil {
            failure = "Vetro couldn’t load your saved voiceprint. Reversible steps wait for a hand until you "
                + "re-enroll or turn verification off."
        }
    }

    static func canEnroll(on mac: HostSessionController) -> Bool {
        mac.ask.isOn && mac.activeSessionID == nil && mac.currentInputBlock == nil
    }

    @discardableResult
    func setEnabled(_ enabled: Bool, hand: DesktopHand) -> Bool {
        guard hand.source != .program else {
            failure = "Use the mouse, trackpad or keyboard on this Mac to change voice verification."
            return false
        }
        if enabled, !isEnrolled {
            failure = "Enroll your voice with 3 short lines before enabling verification."
            return false
        }
        failure = nil
        isEnabled = enabled
        defaults?.set(enabled, forKey: Self.enabledKey)
        return true
    }

    @discardableResult
    func beginEnrollment(hand: DesktopHand) -> Bool {
        guard hand.source != .program else {
            failure = "Start voice enrollment by hand on this Mac."
            return false
        }
        enrollmentGeneration &+= 1
        captureTask?.cancel()
        captureTask = nil
        isCapturingLine = false
        failure = nil
        enrollment = VoiceprintEnrollment()
        enrollmentState = .enrolling(
            step: 1,
            total: VoiceprintEnrollment.requiredLines,
            prompt: enrollment.currentPrompt,
            error: nil
        )
        return true
    }

    func cancelEnrollment() {
        enrollmentGeneration &+= 1
        captureTask?.cancel()
        captureTask = nil
        isCapturingLine = false
        enrollment = VoiceprintEnrollment()
        enrollmentState = .idle
    }

    @discardableResult
    func captureNextLine(on mac: HostSessionController, hand: DesktopHand) -> Task<Void, Never>? {
        guard hand.source != .program else {
            failure = "Record each enrollment line by hand on this Mac."
            return nil
        }
        guard case .enrolling = enrollmentState, !isCapturingLine else { return nil }
        guard Self.canEnroll(on: mac) else {
            cancelEnrollment()
            failure = "Voice enrollment paused because Ask is unavailable."
            return nil
        }
        mac.ask.services.desktop.endTalk()
        mac.ask.services.desktop.draft.cancel()
        let generation = enrollmentGeneration
        let options = mac.ask.services.preferences
        isCapturingLine = true
        failure = nil
        let task = Task { [weak self, weak mac] in
            guard let self, let mac else { return }
            defer {
                if self.enrollmentGeneration == generation {
                    self.isCapturingLine = false
                    self.captureTask = nil
                }
            }
            do {
                let captured = try await self.captureLineAudio(options.input, options.echo) { [weak self, weak mac] in
                    guard let self, let mac, self.enrollmentGeneration == generation else { return false }
                    return Self.canEnroll(on: mac)
                }
                var samples = captured.samples
                defer { Self.zero(&samples) }
                guard self.enrollmentGeneration == generation, !Task.isCancelled else { return }
                guard Self.canEnroll(on: mac) else {
                    self.cancelEnrollment()
                    self.failure = "Voice enrollment paused because Ask is unavailable."
                    return
                }
                _ = self.recordEnrollmentSamples(samples, sampleRate: captured.sampleRate)
            } catch {
                guard self.enrollmentGeneration == generation, !Task.isCancelled else { return }
                self.enrollmentState = .enrolling(
                    step: self.enrollment.completedLines + 1,
                    total: VoiceprintEnrollment.requiredLines,
                    prompt: self.enrollment.currentPrompt,
                    error: "Couldn’t access the microphone. Check permissions and try again."
                )
            }
        }
        captureTask = task
        return task
    }

    @discardableResult
    func recordEnrollmentSamples(_ samples: [Float], sampleRate: Double) -> VoiceprintEnrollmentOutcome {
        guard case .enrolling = enrollmentState else { return .insufficientAudio }
        let outcome = enrollment.addSample(samples, sampleRate: sampleRate)
        switch outcome {
        case let .recordedLine(completed, _):
            enrollmentState = .enrolling(
                step: completed + 1,
                total: VoiceprintEnrollment.requiredLines,
                prompt: enrollment.currentPrompt,
                error: nil
            )
        case let .completed(newProfile):
            do {
                try store.save(newProfile)
                profile = newProfile
                failure = nil
                enrollmentState = .idle
            } catch {
                failure = "Vetro couldn’t save the voiceprint to the Data Protection Keychain."
                enrollmentState = .idle
            }
        case .insufficientAudio:
            enrollmentState = .enrolling(
                step: enrollment.completedLines + 1,
                total: VoiceprintEnrollment.requiredLines,
                prompt: enrollment.currentPrompt,
                error: "Speak clearly for about a second and try that line again."
            )
        case .inconsistentVoice:
            enrollmentState = .enrolling(
                step: enrollment.completedLines + 1,
                total: VoiceprintEnrollment.requiredLines,
                prompt: enrollment.currentPrompt,
                error: "That line sounded different from the earlier lines. Try again in a quiet room."
            )
        }
        return outcome
    }

    @discardableResult
    func removeProfile(hand: DesktopHand) -> Bool {
        guard hand.source != .program else {
            failure = "Use the mouse, trackpad or keyboard on this Mac to remove your voiceprint."
            return false
        }
        do {
            try store.delete()
        } catch {
            failure = "Vetro couldn’t remove the saved voiceprint."
            return false
        }
        profile = nil
        isEnabled = false
        lastVerification = nil
        cancelEnrollment()
        failure = nil
        defaults?.set(false, forKey: Self.enabledKey)
        return true
    }

    func verifyUtterance(_ samples: [Float], sampleRate: Double) -> VoiceprintVerification {
        guard isEnabled, let profile else {
            lastVerification = nil
            return .insufficientAudio
        }
        let result = judge(samples, sampleRate, profile)
        lastVerification = result
        return result
    }

    private static func zero(_ samples: inout [Float]) {
        for idx in samples.indices { samples[idx] = 0 }
        samples.removeAll(keepingCapacity: false)
    }

    private static func recordLiveLine(
        deviceUID: String,
        echo: Bool,
        isStillAllowed: @escaping @MainActor @Sendable () -> Bool
    ) async throws -> (samples: [Float], sampleRate: Double) {
        let permission = await SpeechAnalyzerDictationBackend().requestMicrophonePermission()
        guard permission == .granted else { throw DictationBackendError.permissionDenied }
        guard isStillAllowed(), !Task.isCancelled else { throw DictationBackendError.cancelled }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1) else {
            throw DictationBackendError.audioEngineFailed("Unsupported format")
        }
        let input = MacAudioInput(uid: deviceUID, echo: echo, captureAudio: true)
        let box = DictationAudioEngineBox(coordinator: nil)
        box.microphone = input
        defer {
            box.stop()
            input.clearSpeechSamples()
        }
        try box.start(targetFormat: format) { _ in }
        let deadline = ContinuousClock.now + .milliseconds(1800)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            guard isStillAllowed(), !Task.isCancelled else { throw DictationBackendError.cancelled }
        }
        return input.snapshotSpeechSamples()
    }
}

@MainActor
@Observable
final class DesktopPhraseCalibration {
    enum State: Equatable {
        case idle
        case calibrating(step: Int, total: Int, prompt: String, error: String?)
        case completed([PhraseCalibrationAlias])
    }

    private var session = PhraseCalibrationSession()
    private(set) var state = State.idle
    private let ear = AskDraft()
    @ObservationIgnored private var watch: Task<Void, Never>?

    var longestLine = Duration.seconds(10)
    var isListening: Bool { ear.isRecording }
    var hasOpenMicrophone: Bool { ear.phase == .listening }
    var heard: String { ear.partial }
    var problem: LocalizedStringResource? { ear.problem }

    func listen(on mac: HostSessionController, using input: (@MainActor (MacAudioInput) -> any DictationInput)? = nil) {
        guard case .calibrating = state, !ear.isRecording, DesktopVoiceprint.canEnroll(on: mac) else { return }
        mac.ask.services.desktop.endTalk()
        mac.ask.services.desktop.draft.cancel()
        closeEar()
        let options = mac.ask.services.preferences
        let audio = MacAudioInput(uid: options.input, echo: options.echo)
        ear.start(
            with: input?(audio) ?? options.speech.backend(audio),
            locale: options.locale,
            completed: { [weak self] in
                guard let self else { return }
                let words = self.ear.text.trimmingCharacters(in: .whitespacesAndNewlines)
                self.ear.clear()
                if !words.isEmpty { self.recordHeard(words) }
            },
            while: { [weak mac] in mac.map(DesktopVoiceprint.canEnroll) ?? false }
        )
        watch = Task { [weak self, weak mac, longestLine, waits = mac.ask.services.desktop.waits] in
            var opened: ContinuousClock.Instant?
            while await (try? waits.watch(.milliseconds(100))) != nil {
                guard let self, self.isListening else { return }
                guard let mac, DesktopVoiceprint.canEnroll(on: mac) else { return self.cancel() }
                if opened == nil, self.ear.phase == .listening { opened = .now }
                if let opened, opened.duration(to: .now) > longestLine { return await self.stopListening() }
            }
        }
    }

    func stopListening() async {
        if ear.phase == .finishing { ear.cancel() } else { await ear.stop() }
    }

    private func closeEar() {
        watch?.cancel()
        watch = nil
        ear.clear()
    }

    func start(lines: [PhraseCalibrationLine] = PhraseCalibrationSession.defaultLines) {
        closeEar()
        session = PhraseCalibrationSession(lines: lines)
        if let first = session.currentLine {
            state = .calibrating(step: 1, total: session.lines.count, prompt: first.prompt, error: nil)
        }
    }

    func cancel() {
        closeEar()
        session = PhraseCalibrationSession()
        state = .idle
    }

    @discardableResult
    func recordHeard(_ transcript: String) -> PhraseCalibrationResult {
        guard case .calibrating = state else { return .invalidInput }
        let result = session.recordHeard(transcript)
        switch result {
        case let .recorded(completed, _):
            let prompt = session.currentLine?.prompt ?? ""
            state = .calibrating(step: completed + 1, total: session.lines.count, prompt: prompt, error: nil)
        case let .completed(aliases):
            state = .completed(aliases)
        case .invalidInput:
            let prompt = session.currentLine?.prompt ?? ""
            state = .calibrating(
                step: session.completedLines + 1,
                total: session.lines.count,
                prompt: prompt,
                error: "Say the phrase clearly and try again."
            )
        }
        return result
    }

    func apply(to preferences: DesktopPreferences) {
        guard case let .completed(aliases) = state else { return }
        preferences.spokenNames = PhraseCalibrationSession.merge(aliases, into: preferences.spokenNames)
        state = .idle
    }
}

extension DesktopAsk {
    func makeTalkAudioInput(front: FrontApp, names: [String], on mac: HostSessionController) -> MacAudioInput {
        let options = mac.ask.services.preferences
        let hints = ["Vetro", front.app.name] + options.spokenNames.values.sorted() + talk.apps.names.prefix(60)
        return MacAudioInput(
            uid: options.input,
            echo: options.echo,
            hints: hints,
            names: names,
            captureAudio: mac.ask.services.voiceprint.isEnabled
        )
    }

    func consumeSpokenVerification(on mac: HostSessionController, from source: MacAudioInput? = nil) -> Bool {
        let input = source ?? audioInput
        let voiceprint = mac.ask.services.voiceprint
        guard voiceprint.isEnabled else {
            input?.clearSpeechSamples()
            return false
        }
        let captured = input?.snapshotSpeechSamples() ?? (samples: [], sampleRate: 0)
        input?.clearSpeechSamples()
        return voiceprint.verifyUtterance(
            captured.samples,
            sampleRate: captured.sampleRate
        ).isVerified
    }

    func applySpokenOrigin(verified: Bool) {
        talk.isSpoken = true
        talk.isFromVoice = true
        talk.isSpeakerVerified = verified
    }

    func beginSpokenRequest(on mac: HostSessionController) {
        applySpokenOrigin(verified: consumeSpokenVerification(on: mac))
    }

    func verifyContinuationSpeaker(on mac: HostSessionController, verified: Bool? = nil) {
        let voiceprint = mac.ask.services.voiceprint
        guard voiceprint.isEnabled else {
            audioInput?.clearSpeechSamples()
            return
        }
        let passed = verified ?? consumeSpokenVerification(on: mac)
        let priorOK = !talk.isFromVoice || talk.isSpeakerVerified
        talk.isFromVoice = true
        talk.isSpeakerVerified = priorOK && passed
    }

    func clearSpokenOrigin() {
        talk.isFromVoice = false
        talk.isSpeakerVerified = false
    }
}
