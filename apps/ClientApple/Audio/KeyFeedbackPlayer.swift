import AudioToolbox
import UIKit

@MainActor
protocol KeyFeedbackPlaying: AnyObject {
    func prepare(_ feedback: KeyFeedback)
    func play(_ sounds: [KeySound], as feedback: KeyFeedback)
}

@MainActor
final class SystemKeyFeedbackPlayer: KeyFeedbackPlaying {
    static let shared = SystemKeyFeedbackPlayer()

    private lazy var tap = UIImpactFeedbackGenerator(style: .light)
    private lazy var ownPress = Self.load("KeyPress")
    private lazy var ownWidePress = Self.load("KeyPressWide")

    func prepare(_ feedback: KeyFeedback) {
        if feedback.tapStrength != nil {
            tap.prepare()
        }
    }

    func play(_ sounds: [KeySound], as feedback: KeyFeedback) {
        guard let strength = feedback.tapStrength else {
            return
        }
        for sound in sounds {
            AudioServicesPlaySystemSoundWithCompletion(soundID(of: sound, in: feedback), nil)
            tap.impactOccurred(intensity: strength)
        }
    }

    private func soundID(of sound: KeySound, in feedback: KeyFeedback) -> SystemSoundID {
        switch (feedback, sound) {
        case (.mechanical, .letter): ownPress
        case (.mechanical, .delete), (.mechanical, .wide): ownWidePress
        case (_, .letter): 1104
        case (_, .delete): 1155
        case (_, .wide): 1156
        }
    }

    private static func load(_ name: String) -> SystemSoundID {
        var id: SystemSoundID = 0
        if let url = Bundle.main.url(forResource: name, withExtension: "wav") {
            AudioServicesCreateSystemSoundID(url as CFURL, &id)
        }
        return id
    }
}
