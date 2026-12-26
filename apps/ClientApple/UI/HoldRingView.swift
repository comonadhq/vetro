import SwiftUI

struct HoldRingView: View {
    static let size: CGFloat = 88

    let store: WorkspaceStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn

    var body: some View {
        let hold = store.shownPictureHold
        GeometryReader { proxy in
            if let hold, !isVoiceOverOn {
                ring
                    .position(hold.point)
                    .transition(reduceMotion ? .opacity : growing(at: hold.point, in: proxy.size))
                    .id(hold.number)
            }
        }
        .animation(.easeOut(duration: 0.2), value: hold?.number)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .sensoryFeedback(trigger: hold?.number) { _, number in
            number == nil ? nil : .impact(weight: .light)
        }
        .onChange(of: hold) { previous, hold in
            if let hold, hold.number != previous?.number || hold.selectsText != previous?.selectsText {
                AccessibilityNotification.Announcement(String(localized: hold.spokenSentence)).post()
            }
        }
    }

    private func growing(at point: CGPoint, in size: CGSize) -> AnyTransition {
        let anchor = UnitPoint(x: point.x / max(size.width, 1), y: point.y / max(size.height, 1))
        return .scale(scale: 0.6, anchor: anchor).combined(with: .opacity)
    }

    private var ring: some View {
        Circle()
            .strokeBorder(.white, lineWidth: 3)
            .overlay(Circle().inset(by: -1).strokeBorder(.black.opacity(0.45), lineWidth: 1))
            .overlay(Circle().inset(by: 3).strokeBorder(.black.opacity(0.45), lineWidth: 1))
            .frame(width: Self.size, height: Self.size)
    }
}

extension PictureHold {
    var spokenSentence: LocalizedStringResource {
        selectsText
            ? "Word selected. Slide to select more, or lift for the menu."
            : "Held. Slide to move, or lift for the menu."
    }
}
