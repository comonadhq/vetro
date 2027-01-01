import Accelerate
import AVFAudio
import Commander
import Foundation
import Testing

@Suite("Voice S4 speaker verification, phrase calibration and bounded backends")
struct VoiceS4Tests {
    private func formantVoice(
        f0Hz: Double,
        formantsHz: [Double],
        durationSeconds: Double = 0.75,
        sampleRate: Double = 16000
    ) -> [Float] {
        let count = Int(sampleRate * durationSeconds)
        let bw = 110.0
        let maxHarmonic = Int((sampleRate * 0.44) / f0Hz)
        var sum = [Double](repeating: 0, count: count)
        for harmonic in 1 ... max(1, maxHarmonic) {
            let freq = f0Hz * Double(harmonic)
            let gain = formantsHz.reduce(1.0 / pow(Double(harmonic), 0.7)) { gain, formant in
                let delta = (freq - formant) / bw
                return gain + 2.2 / (1.0 + delta * delta)
            }
            let step = 2 * Double.pi * freq / sampleRate
            let phases = vDSP.ramp(withInitialValue: 0, increment: step, count: count)
            vDSP.add(multiplication: (vForce.sin(phases), gain * 0.025), sum, result: &sum)
        }
        return vDSP.doubleToFloat(sum)
    }

    private func ownerVoice(variation: Double = 1.0) -> [Float] {
        formantVoice(f0Hz: 180 * variation, formantsHz: [520, 1450, 2650], durationSeconds: 0.2)
    }

    private func closePitchOtherVoice() -> [Float] {
        formantVoice(f0Hz: 184, formantsHz: [780, 2150, 3400], durationSeconds: 0.2)
    }

    private func lowPitchOtherVoice() -> [Float] {
        formantVoice(f0Hz: 112, formantsHz: [420, 1180, 2350], durationSeconds: 0.2)
    }

    @Test("Speaker verification enrolls 3 lines without raw audio and separates voices [prop:voice-speaker-d9-only]")
    func speakerVerificationLaw() throws {
        var enrollment = VoiceprintEnrollment()
        #expect(enrollment.addSample([Float](repeating: 0, count: 16000), sampleRate: 16000) == .insufficientAudio)
        #expect(enrollment.completedLines == 0)

        let line1 = enrollment.addSample(ownerVoice(variation: 0.99), sampleRate: 16000)
        #expect(line1 == .recordedLine(completed: 1, remaining: 2))

        // Different speaker spliced into enrollment must be rejected.
        #expect(enrollment.addSample(lowPitchOtherVoice(), sampleRate: 16000) == .inconsistentVoice)
        #expect(enrollment.completedLines == 1)

        let line2 = enrollment.addSample(ownerVoice(variation: 1.0), sampleRate: 16000)
        #expect(line2 == .recordedLine(completed: 2, remaining: 1))

        let line3 = enrollment.addSample(ownerVoice(variation: 1.01), sampleRate: 16000)
        guard case let .completed(profile) = line3 else {
            Issue.record("Expected completed profile, got \(line3)")
            return
        }

        // Encoded profile holds compact centroids only — zero raw audio.
        let encoded = try JSONEncoder().encode(profile)
        #expect(encoded.count < 8192)
        let decoded = try JSONDecoder().decode(VoiceprintProfile.self, from: encoded)
        #expect(decoded == profile)

        // Same speaker passes; close-pitch different vocal tract and low-pitch speaker fail.
        let same = VoiceprintVerifier.verify(samples: ownerVoice(variation: 1.005), sampleRate: 16000, against: profile)
        #expect(same.isVerified)

        let closeOther = VoiceprintVerifier.verify(samples: closePitchOtherVoice(), sampleRate: 16000, against: profile)
        #expect(!closeOther.isVerified)

        let lowOther = VoiceprintVerifier.verify(samples: lowPitchOtherVoice(), sampleRate: 16000, against: profile)
        #expect(!lowOther.isVerified)

        let quiet = VoiceprintVerifier.verify(
            samples: [Float](repeating: 0.0001, count: 16000),
            sampleRate: 16000,
            against: profile
        )
        #expect(quiet == .insufficientAudio)
    }

    @Test("Speaker verification remains consistent across microphone sample rate changes", .enabled(if: FullRun.isOn))
    func speakerVerificationAcrossSampleRates() {
        var enrollment = VoiceprintEnrollment()
        let ownerAt: (Double, Double) -> [Float] = { variation, rate in
            formantVoice(f0Hz: 180 * variation, formantsHz: [520, 1450, 2650], sampleRate: rate)
        }
        _ = enrollment.addSample(ownerAt(0.99, 48000), sampleRate: 48000)
        _ = enrollment.addSample(ownerAt(1.00, 48000), sampleRate: 48000)
        guard case let .completed(profile) = enrollment.addSample(ownerAt(1.01, 48000), sampleRate: 48000) else {
            Issue.record("48 kHz enrollment did not complete")
            return
        }
        for rate in [16000.0, 44100.0, 48000.0, 96000.0] {
            let result = VoiceprintVerifier.verify(
                samples: ownerAt(1.005, rate),
                sampleRate: rate,
                against: profile
            )
            #expect(result.isVerified, "Expected owner voice at \(rate) Hz to verify, got \(result)")
        }
        let other96k = formantVoice(f0Hz: 184, formantsHz: [780, 2150, 3400], sampleRate: 96000)
        #expect(!VoiceprintVerifier.verify(samples: other96k, sampleRate: 96000, against: profile).isVerified)
    }

    @Test("Real macOS speech cross-speaker separation rejects other voices", .enabled(if: FullRun.isOn))
    func realSpeechCrossSpeakerRejection() throws {
        #if os(macOS)
            let sayPath = "/usr/bin/say"
            guard FileManager.default.isExecutableFile(atPath: sayPath) else { return }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vetro-vp-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }

            func synthesize(_ text: String, voice: String, name: String) -> ([Float], Double)? {
                let url = dir.appendingPathComponent("\(name).wav")
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: sayPath)
                proc.arguments = ["-v", voice, "-o", url.path, "--data-format=LEF32@16000", text]
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    proc.waitUntilExit()
                } catch { return nil }
                guard proc.terminationStatus == 0,
                      let file = try? AVAudioFile(forReading: url),
                      let format = AVAudioFormat(
                          commonFormat: .pcmFormatFloat32,
                          sampleRate: file.fileFormat.sampleRate,
                          channels: 1,
                          interleaved: false
                      ),
                      let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
                else { return nil }
                try? file.read(into: buffer)
                guard let channel = buffer.floatChannelData?[0] else { return nil }
                let count = Int(buffer.frameLength)
                return (Array(UnsafeBufferPointer(start: channel, count: count)), file.fileFormat.sampleRate)
            }

            var enrollment = VoiceprintEnrollment()
            var enrolledProfile: VoiceprintProfile?
            for (idx, prompt) in VoiceprintEnrollment.prompts.enumerated() {
                guard let (samples, rate) = synthesize(prompt, voice: "Samantha", name: "sam_e\(idx)") else { return }
                if case let .completed(profile) = enrollment.addSample(samples, sampleRate: rate) {
                    enrolledProfile = profile
                }
            }
            guard let profile = enrolledProfile else {
                Issue.record("Samantha 3-line enrollment did not complete")
                return
            }

            if let (samCmd, rate) = synthesize("Scroll down", voice: "Samantha", name: "sam_cmd") {
                #expect(VoiceprintVerifier.verify(samples: samCmd, sampleRate: rate, against: profile).isVerified)
            }
            for other in ["Tessa", "Karen", "Moira", "Rishi", "Daniel", "Fred", "Reed", "Flo", "Shelley"] {
                if let (samples, rate) = synthesize("Scroll down", voice: other, name: "\(other)_cmd") {
                    let result = VoiceprintVerifier.verify(samples: samples, sampleRate: rate, against: profile)
                    #expect(
                        !result.isVerified,
                        "Other voice \(other) unexpectedly verified against Samantha: \(result)"
                    )
                }
            }
        #endif
    }

    @Test(
        "Phrase calibration derives safe command aliases and blocks guarded phrases [prop:voice-phrase-calibration]"
    )
    func phraseCalibrationLaw() {
        var session = PhraseCalibrationSession()
        #expect(session.recordHeard("   ") == .invalidInput)

        let step1 = session.recordHeard("open cal ender")
        #expect(step1 == .recorded(completed: 1, remaining: 2))

        let step2 = session.recordHeard("click pre view")
        #expect(step2 == .recorded(completed: 2, remaining: 1))

        let step3 = session.recordHeard("open notes")
        guard case let .completed(aliases) = step3 else {
            Issue.record("Expected completed calibration, got \(step3)")
            return
        }
        #expect(aliases == [
            PhraseCalibrationAlias(heardKey: "cal ender", canonicalName: "Calendar"),
            PhraseCalibrationAlias(heardKey: "pre view", canonicalName: "Preview")
        ])

        #expect(!PhraseCalibrationSession.isSafeAlias(heard: "delete all", canonical: "Calendar"))
        #expect(!PhraseCalibrationSession.isSafeAlias(heard: "send", canonical: "Preview"))
        #expect(!PhraseCalibrationSession.isSafeAlias(heard: "foo then bar", canonical: "Notes"))
        #expect(!PhraseCalibrationSession.isSafeAlias(heard: "type hello", canonical: "Notes"))

        let merged = PhraseCalibrationSession.merge(aliases, into: ["cal ender": "Old"])
        #expect(merged["cal ender"] == "Calendar")
        #expect(merged["pre view"] == "Preview")
    }

    @Test(
        "Bounded planner backend enforces order invariance, allowlist and required apps [prop:voice-bounded-backends]"
    )
    func boundedPlannerBackendLaw() {
        let allowed = ["Open Notes then Scroll down", "Scroll down", "Send"]
        let apps = AppNames(["Notes", "Calendar"])

        let ok = BoundedPlannerSelection.validate(
            backendReady: true,
            firstPass: "Open Notes then Scroll down",
            reversedPass: "Open Notes then Scroll down",
            allowedOptions: allowed,
            requiredApps: ["Notes"],
            stepsForOption: { option in
                option == "Open Notes then Scroll down" ? ["Open Notes", "Scroll down"] : [option]
            },
            apps: apps
        )
        #expect(ok == .accepted("Open Notes then Scroll down"))

        let disagreed = BoundedPlannerSelection.validate(
            backendReady: true,
            firstPass: "Scroll down",
            reversedPass: "Open Notes then Scroll down",
            allowedOptions: allowed
        )
        #expect(disagreed == .rejected(.orderDisagreement))

        let unlisted = BoundedPlannerSelection.validate(
            backendReady: true,
            firstPass: "Run bash rm -rf",
            reversedPass: "Run bash rm -rf",
            allowedOptions: allowed
        )
        #expect(unlisted == .rejected(.unlistedOption))

        let guarded = BoundedPlannerSelection.validate(
            backendReady: true,
            firstPass: "Send",
            reversedPass: "Send",
            allowedOptions: allowed
        )
        #expect(guarded == .rejected(.guardedAction))

        let missingApp = BoundedPlannerSelection.validate(
            backendReady: true,
            firstPass: "Scroll down",
            reversedPass: "Scroll down",
            allowedOptions: allowed,
            requiredApps: ["Calendar"],
            apps: apps
        )
        #expect(missingApp == .rejected(.missingRequiredApp))

        let offline = BoundedPlannerSelection.validate(
            backendReady: false,
            firstPass: "Scroll down",
            reversedPass: "Scroll down",
            allowedOptions: allowed
        )
        #expect(offline == .rejected(.backendUnavailable))
    }
}
