import Commander
import SwiftUI

private let palette = KitPalette.standard

struct DesktopVoiceCalibrationView: View {
    let mac: HostSessionController
    let options: DesktopPreferences
    @State private var calibrationInput = ""

    private var voiceprint: DesktopVoiceprint { mac.ask.services.voiceprint }
    private var calibration: DesktopPhraseCalibration { mac.ask.services.calibration }

    var body: some View {
        voiceprintSection
        calibrationSection
            .onDisappear {
                voiceprint.cancelEnrollment()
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
                    calibration.start()
                }
            case let .calibrating(step, total, prompt, error):
                Text("Line \(step) of \(total) — say “\(prompt)”").font(.callout.weight(.medium))
                TextField("Heard phrase", text: $calibrationInput)
                    .disabled(calibration.isListening)
                if !calibration.heard.isEmpty {
                    Text(verbatim: calibration.heard).font(.caption).foregroundStyle(palette.textSecondary.color)
                }
                if let problem = calibration.problem {
                    Text(problem).font(.caption).foregroundStyle(palette.textDestructive.color)
                }
                if let error { Text(error).font(.caption).foregroundStyle(palette.textDestructive.color) }
                HStack {
                    Button(calibration.isListening ? "Stop Listening" : "Speak Line") {
                        if calibration.isListening {
                            Task { await calibration.stopListening() }
                        } else {
                            calibration.listen(on: mac)
                        }
                    }
                    .disabled(!DesktopVoiceprint.canEnroll(on: mac))
                    Button("Record Line") {
                        _ = calibration.recordHeard(calibrationInput)
                        calibrationInput = ""
                    }
                    .disabled(
                        calibration.isListening
                            || calibrationInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    Button("Cancel") { calibration.cancel() }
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
}
