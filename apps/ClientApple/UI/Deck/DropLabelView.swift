import SwiftUI

private let palette = KitPalette.standard

enum DropLabelPlace {
    static let height: CGFloat = 28
    static let widest: CGFloat = 220
    private static let gap: CGFloat = 22
    private static let edge: CGFloat = 8

    static func center(for pointer: CGPoint, width: CGFloat, in size: CGSize) -> CGPoint {
        let above = pointer.y - gap - height / 2
        let below = pointer.y + gap + height / 2
        let isClear = above - height / 2 >= edge
        let left = edge + width / 2
        return CGPoint(
            x: min(max(pointer.x, left), max(left, size.width - left)),
            y: isClear ? above : min(below, size.height - edge - height / 2)
        )
    }
}

struct DropLabelView: View {
    let cue: DragLockCue
    let pointer: CGPoint
    let size: CGSize

    @State private var width: CGFloat = 120

    var body: some View {
        if let text = cue.spokenValue {
            Text(text)
                .font(.footnote.weight(.semibold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .frame(height: DropLabelPlace.height)
                .frame(maxWidth: DropLabelPlace.widest)
                .fixedSize()
                .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
                .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
                .position(DropLabelPlace.center(for: pointer, width: width, in: size))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .transition(.opacity)
        }
    }
}

struct DragLockAnnouncer: ViewModifier {
    let cue: DragLockCue

    func body(content: Content) -> some View {
        content.onChange(of: cue) { previous, next in
            if previous == .none {
                announce("Drag locked. Slide to drag, then tap to drop.")
            } else if next == .none {
                announce("Drag ended.")
            }
        }
    }

    private func announce(_ sentence: LocalizedStringResource) {
        AccessibilityNotification.Announcement(String(localized: sentence)).post()
    }
}
