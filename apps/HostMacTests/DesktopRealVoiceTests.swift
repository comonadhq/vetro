import Foundation
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@MainActor
@Suite("The real voice check guards the steps of Ask", .enabled(if: FullRun.isOn), .timeLimit(.minutes(1)))
struct DesktopRealVoiceTests {
    private let suite = DesktopAskTests()

    private func voice(_ pitch: Double, _ formants: [Double]) -> [Float] {
        let rate = 16000.0
        let harmonics = 1 ... Int(rate * 0.44 / pitch)
        let gains = harmonics.map { harmonic in
            formants.reduce(1 / pow(Double(harmonic), 0.7)) { gain, formant in
                let distance = (pitch * Double(harmonic) - formant) / 110
                return gain + 2.2 / (1 + distance * distance)
            }
        }
        return (0 ..< Int(rate * 0.7)).map { index in
            let angle = 2 * Double.pi * pitch * Double(index) / rate
            return Float(zip(harmonics, gains).reduce(0) { $0 + $1.1 * sin(angle * Double($1.0)) } * 0.025)
        }
    }

    @Test("Three spoken lines enroll the owner, whose step runs, and another voice waits for a hand")
    func enrolledOwnerRunsAStep() async throws {
        let mac = try suite.makeFreeMac()
        let (desktop, voiceprint) = (mac.ask.services.desktop, mac.ask.services.voiceprint)
        defer { desktop.reset() }
        let owner = [520.0, 1450, 2650]
        #expect(voiceprint.beginEnrollment(hand: DesktopHand(.hardware)))
        for pitch in [178.2, 180, 181.8] {
            voiceprint.captureLineAudio = { _, _, _ in (self.voice(pitch, owner), 16000) }
            let line = try #require(voiceprint.captureNextLine(on: mac, hand: DesktopHand(.hardware)))
            await line.value
        }
        #expect(voiceprint.isEnrolled && voiceprint.setEnabled(true, hand: DesktopHand(.hardware)))

        suite.windows.show([.window("Canvas", [.box("Grid", 0).placed(x: 100, y: 100)])])
        for (samples, isOwner) in [(voice(184, [780, 2150, 3400]), false), (voice(180, owner), true)] {
            let input = MacAudioInput(uid: "", echo: false, captureAudio: true)
            try MadeVoice.play(samples, into: input)
            desktop.audioInput = input
            await desktop.take(utterance: "turn on Grid", on: mac)
            #expect(desktop.awaitsApproval == !isOwner && suite.windows.pressed == (isOwner ? ["Grid"] : []))
            desktop.reset()
        }
    }
}
