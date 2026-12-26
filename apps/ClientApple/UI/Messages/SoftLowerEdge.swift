import SwiftUI

extension View {
    func softLowerEdge(emptyEnd: CGFloat = 0) -> some View {
        modifier(SoftLowerEdge(emptyEnd: emptyEnd))
    }

    func onMoreBelow(emptyEnd: CGFloat = 0, _ change: @escaping (Bool) -> Void) -> some View {
        onScrollGeometryChange(for: Bool.self) { scroll in
            scroll.contentSize.height + scroll.contentInsets.bottom - scroll.visibleRect.maxY > emptyEnd + 1
        } action: { _, isMore in
            change(isMore)
        }
    }
}

private struct SoftLowerEdge: ViewModifier {
    let emptyEnd: CGFloat

    @State private var goesOn = false

    private static let height: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .onMoreBelow(emptyEnd: emptyEnd) { goesOn = $0 }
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
