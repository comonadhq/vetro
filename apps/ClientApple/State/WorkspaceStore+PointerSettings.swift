import CoreGraphics
import Foundation

enum LeftHandPreference {
    static let storageKey = "uk.co.comonad.vetro.client.leftHandedControls"
}

extension ClientScreenState {
    mutating func loadDeviceChoices(from defaults: UserDefaults?) {
        trackingSpeed = TrackingSpeed.load(from: defaults)
        isAutomaticKeyboardOn = AutomaticKeyboardPreference.load(from: defaults)
        keyFeedback = KeyFeedback.load(from: defaults)
        isLeftHanded = defaults?.bool(forKey: LeftHandPreference.storageKey) ?? false
    }
}

extension WorkspaceStore {
    var trackingSpeed: TrackingSpeed {
        screenState.trackingSpeed
    }

    func setTrackingSpeed(_ speed: TrackingSpeed) {
        guard speed != trackingSpeed else {
            return
        }
        screenState.trackingSpeed = speed
        speed.save(to: productivityConfig.toolbarDefaults)
    }

    var isLeftHanded: Bool {
        screenState.isLeftHanded
    }

    func setLeftHanded(_ isOn: Bool) {
        screenState.isLeftHanded = isOn
        productivityConfig.toolbarDefaults?.set(isOn, forKey: LeftHandPreference.storageKey)
    }

    var keyFeedback: KeyFeedback {
        screenState.keyFeedback
    }

    func setKeyFeedback(_ feedback: KeyFeedback) {
        screenState.keyFeedback = feedback
        feedback.save(to: productivityConfig.toolbarDefaults)
    }

    func pointerSurface(in bounds: CGRect) -> PointerSurface {
        PointerSurface(bounds: bounds, pictureSize: shownPictureSize, speed: trackingSpeed)
    }

    func openSpeedCard() {
        if screenSetup.hasGamepad {
            endGamepad()
        }
        screenState.isSpeedCardOpen = true
    }

    func closeSpeedCard() {
        if screenState.isSpeedCardOpen {
            screenState.isSpeedCardOpen = false
        }
    }
}
