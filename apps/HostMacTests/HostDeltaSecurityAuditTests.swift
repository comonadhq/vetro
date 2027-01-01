import AskEngine
import AVFAudio
import Commander
import CoreGraphics
import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("Host Delta Security Audit Regression Tests", .serialized, .timeLimit(.minutes(1)))
struct HostDeltaSecurityAuditTests {
    private let suite = DesktopAskTests()

    @Test("Immediate click target fails closed on foreign PID and missing AXWindow ancestor")
    func immediateClickTargetRejectsForeignPIDAndMissingWindow() throws {
        let front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            opensWebPages: false
        )
        let reader = AccessibilityReader(port: suite.windows)

        suite.windows.show([FakePart(
            role: "AXGroup",
            title: "Overlay",
            parts: [.button("Allow").placed(x: 100, y: 100)]
        )])
        #expect(reader.immediateClickTarget(at: CGPoint(x: 120, y: 110), in: front) == nil)

        suite.windows.show([.window("Prompt", [.button("Allow").placed(x: 100, y: 100)])])
        let buttonEl = try #require(suite.windows.state.withLock {
            $0.parts.first { $0.value.title == "Allow" }?.key
        })
        suite.windows.state.withLock { $0.elementPIDs[buttonEl] = FakeJobWindows.processID + 100 }
        #expect(reader.immediateClickTarget(at: CGPoint(x: 120, y: 110), in: front) == nil)

        suite.windows.state.withLock { $0.elementPIDs.removeAll() }
        let valid = reader.immediateClickTarget(at: CGPoint(x: 120, y: 110), in: front)
        #expect(valid?.name == "Allow" && valid?.kind == .button)
    }

    @Test("Watch-and-Learn drops clicks on overlapping foreign-PID elements without coordinate fallback")
    func skillRecorderRejectsForeignOverlayWithoutCoordinateFallback() async throws {
        let recorderSuite = DesktopSkillRecorderTests()
        try await recorderSuite.withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))

            recorderSuite.windows.show([.window("Letter", [.button("Preview").placed(x: 100, y: 100)])])
            let buttonEl = try #require(recorderSuite.windows.state.withLock {
                $0.parts.first { $0.value.title == "Preview" }?.key
            })
            recorderSuite.windows.state.withLock {
                $0.elementPIDs[buttonEl] = FakeJobWindows.processID + 200
            }
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 110)), on: mac)
            #expect(await !recorder.finishForReview(named: "Blocked Overlay", on: mac))

            recorderSuite.windows.state.withLock { $0.elementPIDs.removeAll() }
            #expect(recorder.start(on: mac))
            recorder.enqueueHardwareInput(.mouseDown(source: 0, point: CGPoint(x: 120, y: 110)), on: mac)
            #expect(await recorder.finishForReview(named: "Native Click", on: mac))
            #expect(recorder.draft?.steps.map(\.action).contains(.press(name: "Preview")) == true)
        }
    }

    private func focusTextField(in recorderSuite: DesktopSkillRecorderTests, parts: [FakePart]) throws {
        recorderSuite.windows.show([.window("Letter", parts)])
        let element = try #require(recorderSuite.windows.state.withLock {
            $0.parts.first { $0.value.role == "AXTextField" }?.key
        })
        recorderSuite.textFocus.state.withLock {
            $0.focused = FocusedElement(element: element, role: "AXTextField", subrole: nil, isEditable: true)
        }
    }

    @Test("Watch-and-Learn keyboard capture rejects web-area and modal-sheet fields")
    func skillRecorderRejectsWebAreaAndModalTyping() async throws {
        let recorderSuite = DesktopSkillRecorderTests()
        try await recorderSuite.withHost { mac, _, _ in
            let recorder = mac.ask.services.desktop.talk.recorder
            #expect(recorder.start(on: mac))

            let webField = FakePart(
                role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 100, width: 120, height: 24)
            )
            try focusTextField(in: recorderSuite, parts: [FakePart(role: "AXWebArea", parts: [webField])])
            #expect(recorder.validateKeyForEnqueue(
                source: 0, keyCode: 0, characters: "a", modifiers: [], on: mac
            ) == nil)
            await recorder.recordHardwareKey(
                source: 0, keyCode: 0, characters: "a", hasShortcutModifiers: false, on: mac
            )
            #expect(!recorder.canFinishRecording && recorder.typingBuffer.isEmpty)

            let sheetField = FakePart(
                role: "AXTextField", title: "Reason", frame: CGRect(x: 100, y: 120, width: 120, height: 24)
            )
            try focusTextField(in: recorderSuite, parts: [FakePart(role: "AXSheet", parts: [sheetField])])
            #expect(recorder.validateKeyForEnqueue(
                source: 0, keyCode: 0, characters: "b", modifiers: [], on: mac
            ) == nil)
            await recorder.recordHardwareKey(
                source: 0, keyCode: 0, characters: "b", hasShortcutModifiers: false, on: mac
            )
            #expect(!recorder.canFinishRecording && recorder.typingBuffer.isEmpty)

            let nativeField = FakePart(
                role: "AXTextField", title: "Subject", frame: CGRect(x: 100, y: 140, width: 120, height: 24)
            )
            try focusTextField(in: recorderSuite, parts: [nativeField])
            #expect(recorder.validateKeyForEnqueue(
                source: 0, keyCode: 0, characters: "c", modifiers: [], on: mac
            ) != nil)
            await recorder.recordHardwareKey(
                source: 0, keyCode: 0, characters: "c", hasShortcutModifiers: false, on: mac
            )
            #expect(await recorder.finishForReview(named: "Subject Entry", on: mac))
            let actions = recorder.draft?.steps.map(\.action) ?? []
            #expect(actions.count == 2 && actions.first == .openApp(bundleID: "com.example.letter", appName: "Letter"))
            if case let .typeSlot(_, field) = actions.last {
                #expect(field == "Subject")
            } else {
                Issue.record("Expected typeSlot step, got \(actions)")
            }
        }
    }

    private static let ownerLines = [0.99, 1.0, 1.01].map {
        voiceSamples(f0Hz: 180 * $0, formantsHz: [520, 1450, 2650])
    }

    private static let ownerVoice = ownerLines[1]
    private static let otherVoice = voiceSamples(f0Hz: 184, formantsHz: [780, 2150, 3400])

    private static func voiceSamples(f0Hz: Double, formantsHz: [Double]) -> [Float] {
        let rate = 16000.0
        let count = Int(rate * 0.1)
        let maxHarmonic = Int((rate * 0.44) / f0Hz)
        return (0 ..< count).map { idx in
            let t = Double(idx) / rate
            var sum = 0.0
            for h in 1 ... max(1, maxHarmonic) {
                let f = f0Hz * Double(h)
                var gain = 1.0 / pow(Double(h), 0.7)
                for fm in formantsHz {
                    let d = (f - fm) / 110.0
                    gain += 2.2 / (1.0 + d * d)
                }
                sum += gain * sin(2 * Double.pi * f * t)
            }
            return Float(sum * 0.025)
        }
    }

    private func feedVoice(_ samples: [Float], into input: MacAudioInput) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let channel = try #require(buffer.floatChannelData?[0])
        for idx in samples.indices { channel[idx] = samples[idx] }
        input.prepareForSpeech(buffer)
    }

    private func enrollOwnerVoice(_ mac: HostSessionController) async throws {
        let voiceprint = mac.ask.services.voiceprint
        let lines = Self.ownerLines
        var idx = 0
        voiceprint.captureLineAudio = { _, _, _ in
            defer { idx += 1 }
            return (lines[min(idx, lines.count - 1)], 16000)
        }
        #expect(voiceprint.beginEnrollment(hand: DesktopHand(.hardware)))
        for _ in 0 ..< 3 {
            let task = try #require(voiceprint.captureNextLine(on: mac, hand: DesktopHand(.hardware)))
            await task.value
        }
        #expect(voiceprint.setEnabled(true, hand: DesktopHand(.hardware)))
    }

    @Test("Watch-and-Learn voice commands require verified owner when voiceprint is enabled and trust")
    func unverifiedVoiceCannotControlWatchAndLearn() async throws {
        suite.windows.show([.window("Letter", [.button("Send").placed(x: 100, y: 100)])])
        let mac = try suite.makeMac()
        mac.turnAsk(true)
        let desktop = mac.ask.services.desktop
        defer { desktop.talk.recorder.cancel()
            desktop.reset()
        }
        try await enrollOwnerVoice(mac)

        let input = MacAudioInput(uid: "", echo: false, captureAudio: true)
        desktop.audioInput = input
        let (owner, other) = (Self.ownerVoice, Self.otherVoice)

        try feedVoice(other, into: input)
        await desktop.take(utterance: "Watch me and learn", on: mac)
        #expect(!desktop.talk.recorder.isRecording && desktop.talk.notice == .approveByHand)

        try feedVoice(owner, into: input)
        await desktop.take(utterance: "Watch me and learn", on: mac)
        #expect(desktop.talk.recorder.isRecording)

        try feedVoice(other, into: input)
        await desktop.take(utterance: "Stop", on: mac)
        #expect(desktop.talk.recorder.isRecording && desktop.talk.notice == .approveByHand)

        try feedVoice(other, into: input)
        await desktop.take(utterance: "Done, call it Hijack", on: mac)
        #expect(desktop.talk.recorder.isRecording && desktop.talk.notice == .approveByHand)

        try feedVoice(owner, into: input)
        await desktop.take(utterance: "Cancel recording", on: mac)
        #expect(!desktop.talk.recorder.isRecording)

        #expect(mac.ask.services.voiceprint.setEnabled(false, hand: DesktopHand(.hardware)))
        let handled = await desktop.handleWatchLearnCommand(
            "Watch me and learn", on: mac, origin: .voice(verified: false, trusted: false)
        )
        #expect(handled && !desktop.talk.recorder.isRecording && desktop.talk.notice == .approveByHand)
    }
}

extension HostDeltaSecurityAuditTests {
    @Test("Utterances during or right after TTS require hand approval unless voiceprint verifies owner")
    func utteranceDuringOrRightAfterTTSCannotRunUnasked() async throws {
        let mac = try suite.makeFreeMac()
        let grid = FakePart(role: "AXCheckBox", title: "Grid", number: 0).placed(x: 100, y: 100)
        suite.windows.show([.window("Canvas", [grid])])
        let desktop = mac.ask.services.desktop
        defer {
            desktop.stopSpeaking()
            desktop.talk.recorder.cancel()
            desktop.reset()
        }
        let voice = SilentSpeechDouble()

        desktop.beginSpeaking("You can review this canvas first.", using: voice)
        await desktop.take(utterance: "turn on Grid", on: mac)
        #expect(desktop.awaitsApproval && suite.windows.pressed.isEmpty && !desktop.talk.isTrusted)
        desktop.reset()

        desktop.beginSpeaking("You can review this canvas first.", using: voice)
        desktop.stopSpeaking()
        await desktop.take(utterance: "turn on Grid", on: mac)
        #expect(desktop.awaitsApproval && suite.windows.pressed.isEmpty && !desktop.talk.isTrusted)
        desktop.reset()

        await desktop.take(utterance: "Watch me and learn", on: mac)
        #expect(!desktop.talk.recorder.isRecording && desktop.talk.notice == .approveByHand)

        try await enrollOwnerVoice(mac)
        let input = MacAudioInput(uid: "", echo: false, captureAudio: true)
        desktop.audioInput = input
        desktop.beginSpeaking("You can review this canvas first.", using: voice)
        desktop.stopSpeaking()
        try feedVoice(Self.otherVoice, into: input)
        await desktop.take(utterance: "turn on Grid", on: mac)
        #expect(desktop.awaitsApproval && suite.windows.pressed.isEmpty && !desktop.talk.isTrusted)
        desktop.reset()

        desktop.beginSpeaking("You can review this canvas first.", using: voice)
        desktop.stopSpeaking()
        desktop.audioInput = input
        try feedVoice(Self.ownerVoice, into: input)
        await desktop.take(utterance: "turn on Grid", on: mac)
        #expect(!desktop.awaitsApproval && suite.windows.pressed == ["Grid"] && desktop.talk.isTrusted)
        desktop.reset()

        #expect(mac.ask.services.voiceprint.setEnabled(false, hand: DesktopHand(.hardware)))
        suite.windows.show([.window("Canvas", [grid])])
        desktop.talk.lastSpeechEndedAt = .now - .seconds(4)
        desktop.talk.recentSpeech = nil
        await desktop.take(utterance: "turn on Grid", on: mac)
        #expect(!desktop.awaitsApproval && suite.windows.pressed == ["Grid", "Grid"])
    }

    @Test("Preview dictation and voice-command continuations stay untrusted during speech tail")
    func dictationAndVoiceCommandsStayUntrustedDuringSpeechTail() async throws {
        let mac = try suite.makeFreeMac()
        mac.ask.services.preferences.previewSpeech = true
        let grid = FakePart(role: "AXCheckBox", title: "Grid", number: 0).placed(x: 100, y: 100)
        suite.windows.show([.window("Canvas", [grid])])
        let desktop = mac.ask.services.desktop
        defer {
            desktop.stopSpeaking()
            desktop.draft.cancel()
            desktop.commands.clear()
            desktop.reset()
        }
        let voice = SilentSpeechDouble()
        let backend = FakeDictationBackend()

        desktop.beginSpeaking("You can review this canvas first.", using: voice)
        desktop.dictate(on: mac, using: backend)
        try await suite.waitUntil { desktop.draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("turn on Grid"))
        await desktop.draft.stop()
        try await suite.waitUntil { desktop.awaitsApproval }
        #expect(suite.windows.pressed.isEmpty && !desktop.talk.isTrusted)

        desktop.reset()
        let second = FakePart(role: "AXCheckBox", title: "Grid", number: 0).placed(x: 200, y: 100)
        suite.windows.show([.window("Canvas", [grid, second])])
        await desktop.find(on: mac, trusted: true)
        desktop.words = "turn on Grid"
        await desktop.find(on: mac, trusted: true)
        guard case .choose = desktop.phase else {
            Issue.record("Expected choose phase, got \(desktop.phase)")
            return
        }
        desktop.talk.lastSpeechEndedAt = .now
        let cmdBackend = FakeDictationBackend()
        desktop.listenForCommands(on: mac, using: cmdBackend)
        try await suite.waitUntil { desktop.commands.phase == .listening }
        let cmdSession = try #require(cmdBackend.latestSession)
        cmdSession.emit(.volatile("Choose"))
        try await suite.waitUntil { desktop.talk.heardDuringSpeech }
        desktop.talk.lastSpeechEndedAt = .now - .seconds(4)
        desktop.talk.recentSpeech = nil
        cmdSession.emit(.finalized("Choose one"))
        try await suite.waitUntil { desktop.awaitsApproval }
        #expect(suite.windows.pressed.isEmpty && !desktop.talk.isTrusted)
    }

    @Test("Surface change during biometric confirmation restores both arbiter and engine input after close")
    func surfaceChangeDuringConfirmationRestoresArbiterAndEngineInput() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let initialSurface = try await harness.awaitNextSurfaceOutcome()
        let requestID = UUID()

        try await harness.send(.biometricReconfirm(.request(requestID: requestID)))
        try await suite.waitUntil { harness.controller.biometricReconfirm.prompt?.requestID == requestID }

        let switched = try await harness.requestSurface { .selectDisplay(requestID: $0, displayID: 1) }
        #expect(switched.surfaceRevision >= initialSurface.surfaceRevision)

        let blocked = try SurfaceInput(
            surfaceRevision: switched.surfaceRevision,
            event: .key(scancode: 0, isDown: true, modifiers: [])
        )
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: blocked.encode()))
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.injector.count() == 0)

        await harness.controller.resolveBiometricReconfirmDenial(requestID: requestID)
        try await suite.waitUntil { !harness.controller.isRemoteInputPausedForLocalConfirmation }

        let restored = try SurfaceInput(
            surfaceRevision: switched.surfaceRevision,
            event: .key(scancode: 0, isDown: true, modifiers: [])
        )
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: restored.encode()))
        try await suite.waitUntil { harness.injector.count() > 0 }
        #expect(harness.injector.count() > 0)
    }
}

@MainActor
private final class SilentSpeechDouble: AnswerSpeech {
    private(set) var isSpeaking = false
    func read(_: String) { isSpeaking = true }
    func stop() { isSpeaking = false }
}
