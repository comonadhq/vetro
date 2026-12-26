import SwiftUI

extension View {
    func softLowerEdge() -> some View {
        modifier(SoftLowerEdge())
    }

    func onMoreBelow(_ change: @escaping (Bool) -> Void) -> some View {
        onScrollGeometryChange(for: Bool.self) { scroll in
            scroll.contentSize.height + scroll.contentInsets.bottom - scroll.visibleRect.maxY > 1
        } action: { _, isMore in
            change(isMore)
        }
    }
}

private struct SoftLowerEdge: ViewModifier {
    @State private var goesOn = false

    private static let height: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .onMoreBelow { goesOn = $0 }
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(
                        colors: [.black, .black.opacity(goesOn ? 0 : 1)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: Self.height)
                }
            }
    }
}
