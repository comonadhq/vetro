import SwiftUI

extension View {
    func softLowerEdge() -> some View {
        modifier(SoftLowerEdge())
    }
}

private struct SoftLowerEdge: ViewModifier {
    @State private var goesOn = false

    private static let height: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: Bool.self) { scroll in
                scroll.contentSize.height + scroll.contentInsets.bottom - scroll.visibleRect.maxY > 1
            } action: { _, isMore in
                goesOn = isMore
            }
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
