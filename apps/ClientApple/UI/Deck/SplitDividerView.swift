import SwiftUI

struct SplitDividerDrag: Equatable {
    private(set) var start: Double?

    mutating func share(from reached: Double, movedBy points: CGFloat, in height: CGFloat) -> Double {
        let start = start ?? reached
        self.start = start
        return SplitPictureShare.moved(from: start, by: points, in: height)
    }

    mutating func finish() {
        start = nil
    }
}

struct SplitDividerView: View {
    static let height: CGFloat = 28
    private static let step = 0.05

    @Binding var share: Double
    let reachedShare: Double
    let containerHeight: CGFloat

    @State private var drag = SplitDividerDrag()
    @GestureState private var isTouched = false

    var body: some View {
        Capsule()
            .fill(.white)
            .frame(width: drag.start == nil ? 48 : 60, height: 5)
            .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .updating($isTouched) { _, state, _ in state = true }
                    .onChanged { value in
                        share = drag.share(from: reachedShare, movedBy: value.translation.height, in: containerHeight)
                    }
            )
            .onChange(of: isTouched) { _, isTouched in
                if !isTouched {
                    drag.finish()
                }
            }
            .animation(.easeOut(duration: 0.15), value: drag.start == nil)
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
