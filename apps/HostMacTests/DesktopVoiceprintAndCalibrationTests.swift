import AskEngine
import AVFAudio
import Commander
import CoreProtocol
import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Desktop voiceprint verification, calibration and bounded backends", .serialized, .timeLimit(.minutes(1)))
struct DesktopVoiceprintAndCalibrationTests {
    private let suite = DesktopAskTests()

    private func formantVoice(
        f0Hz: Double,
        formantsHz: [Double],
        durationSeconds: Double = 0.7,
        sampleRate: Double = 16000
    ) -> [Float] {
        let count = Int(sampleRate * durationSeconds)
        let bw = 110.0
        let maxHarmonic = Int((sampleRate * 0.44) / f0Hz)
        return (0 ..< count).map { index in
            let time = Double(index) / sampleRate
            var sample = 0.0
            for harmonic in 1 ... max(1, maxHarmonic) {
                let freq = f0Hz * Double(harmonic)
                var gain = 1.0 / pow(Double(harmonic), 0.7)
                for formant in formantsHz {
                    let delta = (freq - formant) / bw
                    gain += 2.2 / (1.0 + delta * delta)
                }
                sample += gain * sin(2 * Double.pi * freq * time)
            }
            return Float(sample * 0.025)
        }
    }

    private func ownerVoice(variation: Double = 1.0) -> [Float] {
        formantVoice(f0Hz: 180 * variation, formantsHz: [520, 1450, 2650])
    }

    private func otherVoice() -> [Float] {
        formantVoice(f0Hz: 184, formantsHz: [780, 2150, 3400])
    }

    private func feedAudio(_ samples: [Float], into input: MacAudioInput, sampleRate: Double = 16000) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
        let buffer = try #require(
            AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))
        )
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let channel = try #require(buffer.floatChannelData?[0])
        for idx in samples.indices { channel[idx] = samples[idx] }
        input.prepareForSpeech(buffer)
    }

    private func enrollAndEnable(_ voiceprint: DesktopVoiceprint, on mac: HostSessionController) async throws {
        let lines = [ownerVoice(variation: 0.99), ownerVoice(variation: 1.0), ownerVoice(variation: 1.01)]
        var index = 0
        voiceprint.captureLineAudio = { _, _, _ in
            let current = lines[min(index, lines.count - 1)]
            index += 1
            return (current, 16000)
        }
        #expect(voiceprint.beginEnrollment(hand: DesktopHand(.hardware)))
        for _ in 0 ..< 3 {
            let task = try #require(voiceprint.captureNextLine(on: mac, hand: DesktopHand(.hardware)))
            await task.value
        }
        #expect(voiceprint.isEnrolled)
        #expect(voiceprint.setEnabled(true, hand: DesktopHand(.hardware)))
    }

    @Test("3-line enrollment requires a hand, discards raw audio and fails closed on Keychain error")
    func enrollmentHandOnlyAndFailClosedKeychain() async throws {
        let mac = try suite.makeFreeMac()
        let voiceprint = mac.ask.services.voiceprint

        #expect(!voiceprint.beginEnrollment(hand: DesktopHand(.program)))
        #expect(!voiceprint.setEnabled(true, hand: DesktopHand(.hardware)))
        #expect(voiceprint.beginEnrollment(hand: DesktopHand(.hardware)))
        #expect(voiceprint.captureNextLine(on: mac, hand: DesktopHand(.program)) == nil)

        voiceprint.captureLineAudio = { _, _, isStillAllowed in
            self.suite.power.setSecureEventInputEnabled(true)
            #expect(!isStillAllowed())
            return (self.ownerVoice(), 16000)
        }
        let blockedTask = try #require(voiceprint.captureNextLine(on: mac, hand: DesktopHand(.hardware)))
        await blockedTask.value
        #expect(voiceprint.enrollmentState == .idle && !voiceprint.isEnrolled)

        suite.power.setSecureEventInputEnabled(false)
        try await enrollAndEnable(voiceprint, on: mac)
        #expect(voiceprint.isEnabled)
        #expect(!voiceprint.setEnabled(false, hand: DesktopHand(.program)))
        #expect(!voiceprint.removeProfile(hand: DesktopHand(.program)))
        #expect(voiceprint.removeProfile(hand: DesktopHand(.hardware)))
        #expect(!voiceprint.isEnrolled && !voiceprint.isEnabled)

        // S3: Failed Keychain read keeps saved enabled requirement active and fails closed on D9.
        let suiteName = "vetro-vp-failclosed-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let savedStore = InMemoryVoiceprintStore()
        let initial = DesktopVoiceprint(defaults: defaults, store: savedStore)
        #expect(initial.beginEnrollment(hand: DesktopHand(.hardware)))
        _ = initial.recordEnrollmentSamples(ownerVoice(variation: 0.99), sampleRate: 16000)
        _ = initial.recordEnrollmentSamples(ownerVoice(variation: 1.0), sampleRate: 16000)
        _ = initial.recordEnrollmentSamples(ownerVoice(variation: 1.01), sampleRate: 16000)
        #expect(initial.setEnabled(true, hand: DesktopHand(.hardware)))

        let brokenKeychain = DesktopVoiceprint(defaults: defaults, store: InMemoryVoiceprintStore(initial: nil))
        #expect(brokenKeychain.isEnabled && !brokenKeychain.isEnrolled && brokenKeychain.failure != nil)
        #expect(!brokenKeychain.verifyUtterance(ownerVoice(), sampleRate: 16000).isVerified)
        #expect(brokenKeychain.setEnabled(false, hand: DesktopHand(.hardware)))
        #expect(!brokenKeychain.isEnabled)
    }

    @Test("Voiceprint gates D9 unasked steps only and never approves destructive steps [prop:voice-speaker-d9-only]")
    func voiceprintGatesD9OnlyNeverDestructive() async throws {
        let mac = try suite.makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        try await enrollAndEnable(mac.ask.services.voiceprint, on: mac)

        let grid = FakePart(role: "AXCheckBox", title: "Grid", number: 0).placed(x: 100, y: 100)
        let close = FakePart.button("Close").placed(x: 200, y: 100)
        suite.windows.show([.window("Canvas", [grid, close])])

        let otherInput = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(otherVoice(), into: otherInput)
        desktop.audioInput = otherInput
        await desktop.take(utterance: "turn on Grid", on: mac)
        #expect(desktop.awaitsApproval && suite.windows.pressed.isEmpty)
        #expect(otherInput.snapshotSpeechSamples().samples.isEmpty)
        desktop.reset()

        let ownerInput = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(ownerVoice(), into: ownerInput)
        desktop.audioInput = ownerInput
        await desktop.take(utterance: "turn on Grid", on: mac)
        #expect(!desktop.awaitsApproval && suite.windows.pressed == ["Grid"])
        desktop.reset()

        try feedAudio(ownerVoice(), into: ownerInput)
        desktop.audioInput = ownerInput
        await desktop.take(utterance: "Close", on: mac)
        #expect(desktop.awaitsApproval && suite.windows.pressed == ["Grid"])
        desktop.reset()

        let menus = FakeMenus([
            FakeItem("File", items: [FakeItem("Close Tab")]),
            FakeItem("View", items: [FakeItem("Reload Page")])
        ])
        let menuMac = try suite.makeFreeMac(menus: menus)
        let menuDesktop = menuMac.ask.services.desktop
        defer { menuDesktop.reset() }
        try await enrollAndEnable(menuMac.ask.services.voiceprint, on: menuMac)

        for phrase in ["close tab", "press command r"] {
            try feedAudio(ownerVoice(), into: ownerInput)
            menuDesktop.audioInput = ownerInput
            await menuDesktop.take(utterance: phrase, on: menuMac)
            #expect(menuDesktop.awaitsApproval && menus.pressed.isEmpty, "\(phrase)")
            menuDesktop.reset()
        }

        desktop.audioInput = MacAudioInput(uid: "", echo: false, captureAudio: true)
        await desktop.take(utterance: "turn on Grid", on: mac)
        #expect(desktop.awaitsApproval)
        desktop.reset()

        let delayedStopInput = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(ownerVoice(), into: delayedStopInput)
        let silentQuarter = [Float](repeating: 0, count: 4000)
        for _ in 0 ..< 16 { try feedAudio(silentQuarter, into: delayedStopInput) }
        desktop.audioInput = delayedStopInput
        await desktop.take(utterance: "turn on Grid", on: mac)
        #expect(!desktop.awaitsApproval && desktop.talk.isSpeakerVerified)
        desktop.reset()
    }

    @Test("Unverified spoken undo waits for hand across Pause/Resume and ignored hardware undo")
    func unverifiedSpokenUndoWaitsForHand() async throws {
        let mac = try suite.makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        try await enrollAndEnable(mac.ask.services.voiceprint, on: mac)

        let bar = FakePart(role: "AXScrollBar", number: 0.5, frame: CGRect(x: 0, y: 10, width: 15, height: 360))
        suite.windows.show([FakePart(
            role: "AXWindow", title: "List", frame: CGRect(x: 0, y: 0, width: 600, height: 400), parts: [bar]
        )])

        let ownerInput = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(ownerVoice(), into: ownerInput)
        desktop.audioInput = ownerInput
        await desktop.take(utterance: "scroll down", on: mac)
        #expect(desktop.talk.undo.latest != nil)

        // S11: An ignored hardware undo while an unverified scroll is awaiting approval must NOT clear voice origin.
        let otherInput = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(otherVoice(), into: otherInput)
        desktop.audioInput = otherInput
        await desktop.take(utterance: "scroll up", on: mac)
        #expect(desktop.isBusy && desktop.talk.isFromVoice && !desktop.runsUnasked(on: mac))
        await desktop.undoLastAction(on: mac, hand: DesktopHand(.hardware))
        #expect(desktop.isBusy && desktop.talk.isFromVoice && !desktop.runsUnasked(on: mac))
        desktop.reset()

        // S2/S6: Unverified spoken "undo that" preserves voice origin across beginLinked AND Pause -> Resume!
        try feedAudio(otherVoice(), into: otherInput)
        desktop.audioInput = otherInput
        await desktop.take(utterance: "undo that", on: mac)
        #expect(desktop.talk.isFromVoice && !desktop.talk.isSpeakerVerified)
        #expect(!desktop.runsUnasked(on: mac) && desktop.awaitsApproval)

        desktop.pause(on: mac)
        #expect(desktop.isPaused)
        await desktop.resume(on: mac)
        #expect(desktop.talk.isFromVoice && !desktop.talk.isSpeakerVerified)
        #expect(!desktop.runsUnasked(on: mac) && desktop.awaitsApproval)
        desktop.reset()
    }

    @Test("Bystander append, Voice Controls resume, and queued utterances preserve per-utterance verification")
    func continuationsAndVoiceControlsRespectVoiceprint() async throws {
        let mac = try suite.makeFreeMac()
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        try await enrollAndEnable(mac.ask.services.voiceprint, on: mac)

        let grid = FakePart(role: "AXCheckBox", title: "Grid", number: 0).placed(x: 100, y: 100)
        let close = FakePart.button("Close").placed(x: 200, y: 100)
        suite.windows.show([.window("Canvas", [grid, close])])

        // S5: Utterance bound to unverified audio cannot inherit a later speaker's audio.
        let otherInput = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(otherVoice(), into: otherInput)
        let boundUnverified = desktop.consumeSpokenVerification(on: mac, from: otherInput)
        let laterOwnerInput = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(ownerVoice(), into: laterOwnerInput)
        desktop.audioInput = laterOwnerInput
        await desktop.take(utterance: "turn on Grid", on: mac, speakerVerified: boundUnverified)
        #expect(desktop.awaitsApproval && suite.windows.pressed.isEmpty)
        desktop.reset()

        // Bystander append downgrades verified plan.
        mac.ask.services.preferences.continuePlan = true
        let input = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(ownerVoice(), into: input)
        desktop.audioInput = input
        await desktop.take(utterance: "Close", on: mac)
        #expect(desktop.talk.isSpeakerVerified && desktop.awaitsApproval)

        try feedAudio(otherVoice(), into: input)
        desktop.audioInput = input
        await desktop.take(utterance: "and then turn on Grid", on: mac)
        #expect(!desktop.talk.isSpeakerVerified)
        await desktop.approve(on: mac)
        if !desktop.awaitsApproval { await desktop.next(on: mac) }
        #expect(desktop.awaitsApproval && suite.windows.pressed == ["Close"])
        desktop.reset()

        // S6: Voice Controls listener verifies speaker on Resume before unasked execution.
        try feedAudio(ownerVoice(), into: input)
        desktop.audioInput = input
        await desktop.take(utterance: "Close", on: mac)
        desktop.pause(on: mac)
        #expect(desktop.isPaused && desktop.talk.isSpeakerVerified)
        let cmdBackend = FakeDictationBackend()
        let cmdAudio = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(otherVoice(), into: cmdAudio)
        desktop.listenForCommands(on: mac, using: cmdBackend, audio: cmdAudio)
        try await suite.waitUntil { desktop.commands.phase == .listening }
        cmdBackend.latestSession?.emit(.finalized("Resume"))
        try await suite.waitUntil { !desktop.isPaused }
        #expect(!desktop.talk.isSpeakerVerified)
        desktop.reset()

        // Draft previewSpeech mode enforces voiceprint verification.
        mac.ask.services.preferences.previewSpeech = true
        let backend = FakeDictationBackend()
        let draftInput = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(otherVoice(), into: draftInput)
        desktop.audioInput = draftInput
        desktop.dictate(on: mac, using: backend)
        try await suite.waitUntil { desktop.draft.phase == .listening }
        backend.latestSession?.emit(.finalized("turn on Grid"))
        await desktop.draft.stop()
        try await suite.waitUntil { desktop.awaitsApproval }
        #expect(suite.windows.pressed == ["Close"])
    }

    @Test("3-line phrase calibration improves command names and leaves literal dictation untouched")
    func threeLinePhraseCalibration() throws {
        let mac = try suite.makeFreeMac()
        let calibration = mac.ask.services.calibration
        let preferences = mac.ask.services.preferences

        calibration.start()
        _ = calibration.recordHeard("open cal ender")
        _ = calibration.recordHeard("click pre view")
        _ = calibration.recordHeard("open Notes")
        guard case let .completed(aliases) = calibration.state else {
            Issue.record("Expected completed calibration, got \(calibration.state)")
            return
        }
        #expect(aliases.contains(PhraseCalibrationAlias(heardKey: "cal ender", canonicalName: "Calendar")))
        #expect(aliases.contains(PhraseCalibrationAlias(heardKey: "pre view", canonicalName: "Preview")))
        calibration.apply(to: preferences)

        #expect(preferences.correcting("open cal ender") == "open Calendar")
        #expect(preferences.correcting("click pre view") == "click Preview")
        #expect(preferences.correcting("type cal ender") == "type cal ender")
    }

    @Test("Bounded planner fallback rejects in-window routes when a named app is uncovered")
    func boundedPlannerValidationAndFallbackAppGuard() async throws {
        let reading = try ScreenReading(
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            controls: [],
            isQuestion: false,
            isComplete: true
        )
        let apps = AppNames(["Letter", "Notes"])
        let consistentModel = FixedChoiceModel(responses: ["Scroll down", "Scroll down"])
        let valid = await SuggestedRoute.propose(goal: "move down", in: reading, apps: apps, model: consistentModel)
        #expect(valid?.steps == ["Scroll down"])

        // S4: Naming "Notes" while "Letter" is frontmost refuses in-window "Scroll down" fallback.
        let crossAppModel = FixedChoiceModel(responses: ["Scroll down", "Scroll down"])
        let rejected = await SuggestedRoute.propose(
            goal: "Arrange Notes for reading", in: reading, apps: apps, model: crossAppModel
        )
        #expect(rejected == nil)

        // End-to-end fallback path through DesktopAsk.take refuses "Scroll down" when "Notes" is named.
        let endToEndModel = FixedChoiceModel(responses: ["Scroll down", "Scroll down", "Scroll down", "Scroll down"])
        let mac = try suite.makeFreeMac(model: endToEndModel, applications: suite.withNotes)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        suite.windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        await desktop.take(utterance: "Arrange Notes for reading", on: mac)
        if case .suggestion = desktop.phase {
            Issue.record("Fallback must not suggest an in-window route when Notes is uncovered")
        }

        let inconsistentModel = FixedChoiceModel(responses: ["Scroll down", "Scroll up"])
        #expect(await SuggestedRoute
            .propose(goal: "move down", in: reading, apps: apps, model: inconsistentModel) == nil)
    }
}

private final class FixedChoiceModel: AskModel, @unchecked Sendable {
    let state = AskModelState.ready
    private let lock = NSLock()
    private var responses: [String]

    init(responses: [String]) {
        self.responses = responses
    }

    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? {
        lock.withLock { responses.isEmpty ? nil : responses.removeFirst() }
    }
}

extension DesktopVoiceprintAndCalibrationTests {
    @Test("Conversational window restore preserves voice origin so unverified speakers await approval")
    func conversationalRestorePreservesVoiceOrigin() async throws {
        let fixture = DesktopAskTests.ScreenFixture(id: 4, title: "Letter")
        let mac = try suite.makeMac(windowServices: HostWindowServices(port: fixture.port, displays: fixture.areas))
        mac.turnAsk(true)
        mac.ask.services.preferences.approval = .destructive
        mac.ask.services.preferences.previewSpeech = false
        let window = try #require(fixture.port.windows(of: FakeJobWindows.processID).first)
        suite.windows.state.withLock { $0.focused = window.element }
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        let voiceprint = mac.ask.services.voiceprint
        try await enrollAndEnable(voiceprint, on: mac)

        let input = MacAudioInput(uid: "", echo: false, captureAudio: true)
        try feedAudio(ownerVoice(), into: input)
        desktop.audioInput = input
        await desktop.take(utterance: "Move window to the left half", on: mac)
        let movedFrame = try #require(fixture.port.frame(4))
        #expect(movedFrame != fixture.original)
        desktop.reset()

        try feedAudio(otherVoice(), into: input)
        desktop.audioInput = input
        await desktop.take(utterance: "undo", on: mac)
        #expect(desktop.talk.isFromVoice && !desktop.talk.isSpeakerVerified)
        guard case .window(_, true) = desktop.phase else {
            Issue.record("Expected pending window restore phase, got \(desktop.phase)")
            return
        }
        #expect(fixture.port.frame(4) == movedFrame)

        desktop.reset()
        try feedAudio(ownerVoice(), into: input)
        desktop.audioInput = input
        await desktop.take(utterance: "undo", on: mac)
        #expect(fixture.port.frame(4) == fixture.original)
        desktop.reset()

        // Hand-started request accepts a verified owner's spoken continuation, while rejecting a bystander.
        desktop.clearSpokenOrigin()
        try feedAudio(ownerVoice(), into: input)
        desktop.audioInput = input
        desktop.verifyContinuationSpeaker(on: mac)
        #expect(desktop.talk.isFromVoice && desktop.talk.isSpeakerVerified)

        desktop.clearSpokenOrigin()
        try feedAudio(otherVoice(), into: input)
        desktop.audioInput = input
        desktop.verifyContinuationSpeaker(on: mac)
        #expect(desktop.talk.isFromVoice && !desktop.talk.isSpeakerVerified)
    }

    @Test("Verified correction to an unverified multi-step voice request keeps retained steps requiring hand approval")
    func verifiedCorrectionKeepsRetainedStepsUnverified() async throws {
        suite.windows.show([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100),
            .button("Export").placed(x: 100, y: 160)
        ])])
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        mac.ask.services.preferences.approval = .destructive
        mac.ask.services.preferences.previewSpeech = false
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }

        let voiceprint = mac.ask.services.voiceprint
        try await enrollAndEnable(voiceprint, on: mac)
        let input = MacAudioInput(uid: "", echo: false, captureAudio: true)
        desktop.audioInput = input

        try feedAudio(otherVoice(), into: input)
        await desktop.take(utterance: "Click Preview then scroll down", on: mac)
        #expect(desktop.talk.isFromVoice && !desktop.talk.isSpeakerVerified)
        #expect(!desktop.remaining.isEmpty)

        try feedAudio(ownerVoice(), into: input)
        await desktop.take(utterance: "No, click Export", on: mac)
        #expect(desktop.talk.isFromVoice && !desktop.talk.isSpeakerVerified)
        #expect(!desktop.remaining.isEmpty)
        #expect(!desktop.runsUnasked(on: mac))
    }

    @Test("Voiceprint audio buffer purges prior owner audio after silence gap and ignored echo")
    func voiceprintPurgesPriorOwnerAudioAfterSilenceGap() async throws {
        suite.windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.reset() }
        try await enrollAndEnable(mac.ask.services.voiceprint, on: mac)

        let input = MacAudioInput(uid: "", echo: false, captureAudio: true)
        let other = otherVoice()
        try feedAudio(ownerVoice(), into: input)
        try feedAudio([Float](repeating: 0, count: 14400), into: input)
        try feedAudio(other, into: input)
        let snapshot = input.snapshotSpeechSamples()
        #expect(snapshot.samples.count == other.count)
        let verdict = mac.ask.services.voiceprint.verifyUtterance(snapshot.samples, sampleRate: snapshot.sampleRate)
        if case .unverified = verdict {} else { Issue.record("Expected unverified, got \(verdict)") }

        desktop.audioInput = input
        desktop.talk.recentSpeech = SpeechEchoFilter.RecentSpeech(
            text: "Click Preview",
            spokeAt: .now,
            isSpeaking: true
        )
        try feedAudio(ownerVoice(), into: input)
        await desktop.take(utterance: "Click Preview", on: mac, speakerVerified: true)
        #expect(input.snapshotSpeechSamples().samples.isEmpty)
        desktop.talk.recentSpeech = nil

        desktop.waitingForWake = true
        try feedAudio(ownerVoice(), into: input)
        #expect(desktop.transcribe("hello world", final: true).isEmpty)
        #expect(input.snapshotSpeechSamples().samples.isEmpty)
    }
}
