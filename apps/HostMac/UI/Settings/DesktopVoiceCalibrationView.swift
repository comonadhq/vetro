import Commander
import SwiftUI

private let palette = KitPalette.standard

struct DesktopVoiceCalibrationView: View {
    let mac: HostSessionController
    let options: DesktopPreferences
    @State private var calibrationInput = ""
    @State private var calibrationDraft = AskDraft()

    private var voiceprint: DesktopVoiceprint { mac.ask.services.voiceprint }
    private var calibration: DesktopPhraseCalibration { mac.ask.services.calibration }

    var body: some View {
        voiceprintSection
        calibrationSection
            .onDisappear {
                voiceprint.cancelEnrollment()
                calibrationDraft.clear()
                calibration.cancel()
            }
    }

    private var voiceprintSection: some View {
        DisclosureGroup("Speaker verification (Destructive steps only)") {
            Text(
                "Optional on-device check for reversible steps under Destructive steps only. "
                    + "Voiceprints stay in the Data Protection Keychain with zero saved audio, "
                    + "and destructive steps always require a hand."
            )
            .font(.callout)
            .foregroundStyle(palette.textSecondary.color)
            if voiceprint.isEnrolled || voiceprint.isEnabled {
                Toggle(
                    "Require my voice for unasked steps",
                    isOn: Binding(
                        get: { voiceprint.isEnabled },
                        set: { value in _ = voiceprint.setEnabled(value, hand: DesktopHand()) }
                    )
                )
                if voiceprint.isEnrolled {
                    Button("Remove Voiceprint", role: .destructive) {
                        _ = voiceprint.removeProfile(hand: DesktopHand())
                    }
                }
            }
            if !voiceprint.isEnrolled, case let .enrolling(step, total, prompt, error) = voiceprint.enrollmentState {
                Text("Line \(step) of \(total): “\(prompt)”").font(.callout.weight(.medium))
                if let error { Text(error).font(.caption).foregroundStyle(palette.textDestructive.color) }
                HStack {
                    Button(voiceprint.isCapturingLine ? "Listening…" : "Record Line") {
                        _ = voiceprint.captureNextLine(on: mac, hand: DesktopHand())
                    }
                    .disabled(voiceprint.isCapturingLine || !DesktopVoiceprint.canEnroll(on: mac))
                    if voiceprint.isCapturingLine { ProgressView().controlSize(.small) }
                    Button("Cancel Enrollment") { voiceprint.cancelEnrollment() }
                }
            } else if !voiceprint.isEnrolled {
                Button("Set Up Voice Verification (3 lines)…") {
                    _ = voiceprint.beginEnrollment(hand: DesktopHand())
                }
            }
            if let failure = voiceprint.failure {
                Text(failure).font(.caption).foregroundStyle(palette.textDestructive.color)
            }
        }
    }

    private var calibrationSection: some View {
        DisclosureGroup("Phrase calibration (3 lines)") {
            Text("Improve command recognition with 3 sample phrases. Raw audio is never saved.")
                .font(.callout)
                .foregroundStyle(palette.textSecondary.color)
            switch calibration.state {
            case .idle:
                Button("Start 3-Line Calibration") {
                    calibrationInput = ""
                    calibrationDraft.clear()
                    calibration.start()
                }
            case let .calibrating(step, total, prompt, error):
                Text("Line \(step) of \(total) — say “\(prompt)”").font(.callout.weight(.medium))
                TextField("Heard phrase", text: $calibrationInput)
                    .disabled(calibrationDraft.isRecording)
                if !calibrationDraft.partial.isEmpty {
                    Text(verbatim: calibrationDraft.partial).font(.caption).foregroundStyle(palette.textSecondary.color)
                }
                if let problem = calibrationDraft.problem {
                    Text(problem).font(.caption).foregroundStyle(palette.textDestructive.color)
                }
                if let error { Text(error).font(.caption).foregroundStyle(palette.textDestructive.color) }
                HStack {
                    Button(calibrationDraft.isRecording ? "Stop Listening" : "Speak Line") {
                        toggleCalibrationDictation()
                    }
                    .disabled(!DesktopVoiceprint.canEnroll(on: mac) || calibrationDraft.phase == .finishing)
                    Button("Record Line") {
                        _ = calibration.recordHeard(calibrationInput)
                        calibrationInput = ""
                    }
                    .disabled(
                        calibrationDraft.isRecording
                            || calibrationInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    Button("Cancel") {
                        calibrationDraft.clear()
                        calibration.cancel()
                    }
                }
            case let .completed(aliases):
                if aliases.isEmpty {
                    Text("No corrections needed — all 3 lines matched.").font(.callout)
                    Button("Done") { calibration.cancel() }
                } else {
                    ForEach(aliases, id: \.heardKey) { alias in
                        Text(verbatim: "\(alias.heardKey) → \(alias.canonicalName)").font(.callout)
                    }
                    HStack {
                        Button("Save Corrections") { calibration.apply(to: options) }
                        Button("Discard") { calibration.cancel() }
                    }
                }
            }
        }
    }

    private func toggleCalibrationDictation() {
        if calibrationDraft.isRecording {
            Task { await calibrationDraft.stop() }
            return
        }
        guard DesktopVoiceprint.canEnroll(on: mac) else { return }
        mac.ask.services.desktop.endTalk()
        mac.ask.services.desktop.draft.cancel()
        calibrationDraft.clear()
        let input = MacAudioInput(uid: options.input, echo: options.echo)
        let backend = options.speech.backend(input)
        calibrationDraft.start(
            with: backend,
            locale: options.locale,
            completed: {
                let heard = calibrationDraft.text.trimmingCharacters(in: .whitespacesAndNewlines)
                calibrationDraft.clear()
                if !heard.isEmpty {
                    calibrationInput = heard
                    _ = calibration.recordHeard(heard)
                    calibrationInput = ""
                }
            },
            while: { [weak mac] in
                guard let mac else { return false }
                return DesktopVoiceprint.canEnroll(on: mac)
            }
        )
    }
}
