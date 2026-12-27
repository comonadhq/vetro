import SwiftUI

struct SplitDividerDrag {
    private(set) var start: (reached: Double, stored: Double)?

    mutating func share(stored: Double, reached: Double, movedBy points: CGFloat, in height: CGFloat) -> Double {
        let start = start ?? (reached, stored)
        self.start = start
        let moved = SplitPictureShare.moved(from: start.reached, by: points, in: height)
        return points < 0 ? moved : max(moved, start.stored)
    }

    mutating func finish() {
        start = nil
    }
}

struct SplitDividerView: View {
    private static let step = 0.05

    let store: WorkspaceStore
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
                        guard !store.isPalmOnControls else {
                            return
                        }
                        share = drag.share(
                            stored: share,
                            reached: reachedShare,
                            movedBy: value.translation.height,
                            in: containerHeight
                        )
                    }
            )
            .gesture(PalmGuard(store: store))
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
                case .increment: share = max(share, SplitPictureShare.clamped(reachedShare + Self.step))
                case .decrement: share = SplitPictureShare.clamped(reachedShare - Self.step)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("workspace.splitDivider")
    }
}
