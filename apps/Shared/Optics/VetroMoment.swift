import SwiftUI

private let palette = KitPalette.standard

struct VetroMoment<Action: View>: View {
    private let title: Text
    private let detail: Text?
    private let action: Action

    init(title: Text, detail: Text? = nil, @ViewBuilder action: () -> Action) {
        self.title = title
        self.detail = detail
        self.action = action()
    }

    var body: some View {
        VStack(spacing: 20) {
            VetroMomentMark()
            VStack(spacing: 8) {
                title
                    .kitType(.moment)
                    .foregroundStyle(palette.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                if let detail {
                    detail
                        .kitType(.detail)
                        .foregroundStyle(palette.textSecondary.color)
                }
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            action
        }
        .frame(maxWidth: .infinity)
    }
}

extension VetroMoment where Action == EmptyView {
    init(title: Text, detail: Text? = nil) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}

private struct VetroMomentMark: View {
    private static let width: CGFloat = 96
    @State private var isShown = false
    @Environment(\.vetroOptics) private var optics

    var body: some View {
        let settle = KitMotion.settle.animation(in: optics)
        let isClosed = isShown || settle == nil
        VetroMark(open: isClosed ? 1 : 0)
            .animation(settle, value: isShown)
            .overlay {
                if optics.glass {
                    VetroSeam()
                        .trim(to: isClosed ? 1 : 0)
                        .stroke(
                            LinearGradient(
                                gradient: VetroPrism.light.gradient,
                                startPoint: UnitPoint(x: 0.5, y: 0.41),
                                endPoint: UnitPoint(x: 0.65, y: 0.84)
                            ),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round)
                        )
                        .animation(settle?.delay(KitMotion.quick.duration), value: isShown)
                }
            }
            .frame(width: Self.width, height: Self.width * 272 / 384)
            .accessibilityHidden(true)
            .onAppear { isShown = true }
        #if os(iOS)
            .sensoryFeedback(.success, trigger: isShown)
        #endif
    }
}
