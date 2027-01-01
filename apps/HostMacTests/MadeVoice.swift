import AVFAudio
import Commander
import Testing
@testable import VetroHost

enum MadeVoice: Float {
    case owner = 0.2
    case other = 0.1

    var samples: [Float] { (0 ..< 1600).map { $0.isMultiple(of: 2) ? rawValue : -rawValue } }

    static func knownOwner() throws -> InMemoryVoiceprintStore {
        let middle = [Float](repeating: 0, count: VoiceprintFeatures.dimensions)
        let profile = try #require(
            VoiceprintProfile(codebook: [middle], mean: middle, medianLogF0: 0, hasPitch: true)
        )
        return InMemoryVoiceprintStore(initial: profile)
    }

    @MainActor
    static func turnOnVerification(on mac: HostSessionController) {
        let voiceprint = mac.ask.services.voiceprint
        voiceprint.judge = { samples, _, _ in
            guard let peak = samples.max() else { return .insufficientAudio }
            return peak == Self.owner.rawValue ? .verified(score: 1) : .unverified(score: 0)
        }
        #expect(voiceprint.setEnabled(true, hand: DesktopHand(.hardware)))
    }

    func speak(into input: MacAudioInput) throws {
        try Self.play(samples, into: input)
    }

    static func play(_ samples: [Float], into input: MacAudioInput) throws {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
        buffer.frameLength = AVAudioFrameCount(samples.count)
        let channel = try #require(buffer.floatChannelData?[0])
        for index in samples.indices { channel[index] = samples[index] }
        input.prepareForSpeech(buffer)
    }
}
