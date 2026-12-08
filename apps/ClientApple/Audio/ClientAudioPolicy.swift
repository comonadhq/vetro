import CoreProtocol
import Foundation

enum ClientAudioPreference {
    static let storageKey = "uk.co.comonad.vetro.client.macAudioEnabled"
}

struct ClientAudioPolicy: Equatable, Sendable {
    let isAudioEnabled: Bool
    let isSceneActive: Bool
    let isPrivacyLocked: Bool
    let isConnected: Bool

    var effectiveActivity: ClientActivity {
        if isPrivacyLocked {
            return .privacyLocked
        }
        return isSceneActive ? .foreground : .background
    }

    var shouldPlayAudio: Bool {
        isConnected && isAudioEnabled && effectiveActivity == .foreground
    }
}
