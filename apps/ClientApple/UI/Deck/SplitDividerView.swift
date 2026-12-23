import SwiftUI

struct SplitDividerView: View {
    static let height: CGFloat = 28
    private static let step = 0.05

    @Binding var share: Double
    let reachedShare: Double
    let containerHeight: CGFloat

    @State private var shareAtStart: Double?

    var body: some View {
        Capsule()
            .fill(.white)
            .frame(width: shareAtStart == nil ? 48 : 60, height: 5)
            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        let start = shareAtStart ?? reachedShare
                        shareAtStart = start
                        share = SplitPictureShare.moved(from: start, by: value.translation.height, in: containerHeight)
                    }
                    .onEnded { _ in shareAtStart = nil }
            )
            .animation(.easeOut(duration: 0.15), value: shareAtStart == nil)
            .hoverEffect(.highlight)
            .accessibilityElement()
            .accessibilityLabel("Mac Picture Size")
            .accessibilityValue(Text(reachedShare, format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: share = SplitPictureShare.clamped(reachedShare + Self.step)
                case .decrement: share = SplitPictureShare.clamped(reachedShare - Self.step)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("workspace.splitDivider")
    }
}
