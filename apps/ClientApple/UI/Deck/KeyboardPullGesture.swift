import SwiftUI

struct KeyboardPullGesture: ViewModifier {
    let goal: KeyboardPull.Goal
    let isOn: Bool
    let isPalm: () -> Bool
    @Binding var pull: KeyboardPull?
    let keysHeight: () -> CGFloat
    let onGoal: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isDown = false
    @State private var isSideways = false

    func body(content: Content) -> some View {
        content
            .highPriorityGesture(drag, isEnabled: isOn)
            .onChange(of: isDown) { _, isDown in
                if !isDown {
                    isSideways = false
                    end(reachesGoal: false)
                }
            }
            .onDisappear {
                if pull?.goal == goal {
                    pull = nil
                }
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: KeyboardPull.startPoints, coordinateSpace: .global)
            .updating($isDown) { _, isDown, _ in isDown = true }
            .onChanged { value in
                if pull == nil, !isSideways {
                    isSideways = !KeyboardPull.starts(with: value.translation)
                }
                guard !isSideways, !isPalm() else {
                    return
                }
                var next = pull ?? KeyboardPull(goal: goal, keysHeight: keysHeight())
                next.moved(by: value.translation)
                pull = next
            }
            .onEnded { value in
                end(reachesGoal: pull?.reachesGoal(speed: value.velocity) == true)
            }
    }

    private func end(reachesGoal: Bool) {
        guard pull != nil else {
            return
        }
        withAnimation(WorkspaceRootView.layoutAnimation(reduceMotion: reduceMotion)) {
            if reachesGoal {
                onGoal()
            }
            pull = nil
        }
    }
}

struct KeyboardHandle: View {
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Image(systemName: "chevron.compact.down")
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.7), radius: 0.5)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                .frame(
                    width: FoldGeometryAdapter.handleSize.width,
                    height: FoldGeometryAdapter.handleSize.height
                )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contentShape(.accessibility, .rect.inset(by: -7))
        .accessibilityLabel("Hide Keyboard")
        .accessibilityIdentifier("workspace.keyboardHandle")
    }
}

struct ThumbRestRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isClosed = false

    static let size: CGFloat = 96
    private static let closingTime = 0.225

    var body: some View {
        Circle()
            .trim(from: 0, to: isClosed || reduceMotion ? 1 : 0)
            .rotation(.degrees(-90))
            .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
            .frame(width: Self.size, height: Self.size)
            .shadow(color: .black.opacity(0.4), radius: 4)
            .onAppear {
                withAnimation(.linear(duration: Self.closingTime)) {
                    isClosed = true
                }
            }
    }
}
