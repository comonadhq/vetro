import SwiftUI

extension VetroOpticalPolicy {
    func highlightDegrees(at pointer: CGPoint?, in size: CGSize) -> Double? {
        guard reflectsTilt, let pointer, size.width > 0, size.height > 0,
              pointer.x.isFinite, pointer.y.isFinite else { return nil }
        let x = 2 * pointer.x / size.width - 1
        let y = 2 * pointer.y / size.height - 1
        return max(-6, min(6, 5 * x + y))
    }
}

extension View {
    func pillHighlight(in shape: some InsettableShape = Capsule()) -> some View {
        modifier(PillHighlight(shape: shape))
    }
}

private struct PillHighlight<Outline: InsettableShape>: ViewModifier {
    let shape: Outline
    @State private var pointer: CGPoint?
    @Environment(\.vetroOptics) private var optics

    private var enabled: Bool {
        #if os(iOS)
            optics.reflectsTilt && UIDevice.current.userInterfaceIdiom == .pad
        #else
            optics.reflectsTilt
        #endif
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if enabled, let pointer {
                    GeometryReader { proxy in
                        if let degrees = optics.highlightDegrees(at: pointer, in: proxy.size) {
                            let size = proxy.size
                            let width = min(size.width * 0.74, size.height * 3.2)
                            Ellipse()
                                .fill(RadialGradient(
                                    colors: [.white.opacity(0.95), .white.opacity(0.5), .clear],
                                    center: .center,
                                    startRadius: 0,
                                    endRadius: width / 2
                                ))
                                .frame(width: width, height: width)
                                .scaleEffect(x: 1, y: 0.23)
                                .rotationEffect(.degrees(degrees))
                                .position(x: size.width * (0.29 + degrees * 0.022), y: 1)
                                .mask(shape.strokeBorder(lineWidth: 1.25))
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .onContinuousHover { phase in
                guard enabled else { return }
                switch phase {
                case let .active(location): pointer = location
                case .ended: pointer = nil
                }
            }
            .onChange(of: enabled) { pointer = nil }
            .onDisappear { pointer = nil }
    }
}
