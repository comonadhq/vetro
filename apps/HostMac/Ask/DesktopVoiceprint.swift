import AccessibilityReader
import AVFAudio
import Commander
import Foundation
import Observation
import Security

protocol VoiceprintStore: Sendable {
    func load() -> VoiceprintProfile?
    func save(_ profile: VoiceprintProfile) throws
    func delete() throws
}

enum VoiceprintStoreError: Error, Equatable {
    case keychainBlockedUnderTests
    case keychainStatus(OSStatus)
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

    private let environment: [String: String]

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
    }

    func load() -> VoiceprintProfile? {
        guard SystemKeychainRecordBackend.isSystemKeychainAccessAllowed(environment: environment) else {
            return nil
        }
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(VoiceprintProfile.self, from: data)
    }

    func save(_ profile: VoiceprintProfile) throws {
        guard SystemKeychainRecordBackend.isSystemKeychainAccessAllowed(environment: environment) else {
            throw VoiceprintStoreError.keychainBlockedUnderTests
        }
        guard let data = try? JSONEncoder().encode(profile) else {
            throw VoiceprintStoreError.encodingFailed
        }
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw VoiceprintStoreError.keychainStatus(updateStatus)
        }
        let addStatus = SecItemAdd(baseQuery.merging(attributes) { $1 } as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw VoiceprintStoreError.keychainStatus(addStatus)
        }
    }

    func delete() throws {
        guard SystemKeychainRecordBackend.isSystemKeychainAccessAllowed(environment: environment) else {
            throw VoiceprintStoreError.keychainBlockedUnderTests
        }
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw VoiceprintStoreError.keychainStatus(status)
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecUseDataProtectionKeychain as String: true
        ]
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
            failure = "Vetro could not load your saved voiceprint. Reversible steps wait for a hand until you "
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
                    error: "Could not access the microphone. Check permissions and try again."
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
                failure = "Vetro could not save the voiceprint to the Data Protection Keychain."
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
            failure = "Vetro could not remove the saved voiceprint."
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
        let result = VoiceprintVerifier.verify(samples: samples, sampleRate: sampleRate, against: profile)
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

    func start(lines: [PhraseCalibrationLine] = PhraseCalibrationSession.defaultLines) {
        session = PhraseCalibrationSession(lines: lines)
        if let first = session.currentLine {
            state = .calibrating(step: 1, total: session.lines.count, prompt: first.prompt, error: nil)
        }
    }

    func cancel() {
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
        talk.isFromVoice = true
        talk.isSpeakerVerified = talk.isSpeakerVerified && passed
    }

    func clearSpokenOrigin() {
        talk.isFromVoice = false
        talk.isSpeakerVerified = false
    }
}
