import CoreGraphics
import SwiftUI

enum TrackpadRest {
    static let dotRadius: CGFloat = 1.1

    static func opacity(takesInput: Bool, isDark: Bool, hasMoreContrast: Bool) -> Float {
        guard takesInput else {
            return 0
        }
        guard !hasMoreContrast else {
            return 0.18
        }
        return isDark ? 0.08 : 0.1
    }

    static func path(of dots: [TrackpadDotField.DotState]) -> CGPath {
        let path = CGMutablePath()
        for dot in dots {
            path.addEllipse(in: .square(at: dot.restPosition, side: 2 * dotRadius))
        }
        return path
    }
}

enum TrackpadWordPreference {
    static let sessions = 3
    static let storageKey = "uk.co.comonad.vetro.client.trackpadWordCount"

    static func isWanted(in defaults: UserDefaults?) -> Bool {
        (defaults?.integer(forKey: storageKey) ?? 0) < sessions
    }

    static func countOne(in defaults: UserDefaults?) {
        let count = defaults?.integer(forKey: storageKey) ?? 0
        defaults?.set(min(count + 1, sessions), forKey: storageKey)
    }
}

extension WorkspaceStore {
    var showsTrackpadWord: Bool {
        touchAndToolbar.namesTrackpad && takesTrackpadInput && visibleGuideCard == nil && !screenState.isSpeedCardOpen
    }

    var takesTrackpadInput: Bool {
        isEffectiveInputEnabled && inputBlockReason == nil
    }

    func nameTrackpadIfNew() {
        touchAndToolbar.namesTrackpad = TrackpadWordPreference.isWanted(in: productivityConfig.gestureGuideDefaults)
    }

    func trackpadTouched() {
        guard touchAndToolbar.namesTrackpad else {
            return
        }
        touchAndToolbar.namesTrackpad = false
        TrackpadWordPreference.countOne(in: productivityConfig.gestureGuideDefaults)
    }
}

struct TrackpadWord: View {
    let store: WorkspaceStore
    var isCovered = false

    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let isShown = store.showsTrackpadWord && !isCovered
        ZStack {
            if isShown {
                Text(WorkspaceAccessibilityCopy.trackpadLabel)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(contrast == .increased ? 0.8 : 0.55))
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.3), value: isShown)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
