import SwiftUI

struct VetroOpticalEdge<Outline: InsettableShape>: View {
    let outline: Outline
    var highlight: CGPoint?
    @Environment(\.pixelLength) private var pixel
    @Environment(\.vetroOptics) private var optics
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if optics.glass {
            GeometryReader { proxy in
                if let highlight, optics.motion == .full {
                    let center = UnitPoint(
                        x: highlight.x / max(1, proxy.size.width),
                        y: highlight.y / max(1, proxy.size.height)
                    )
                    outline.strokeBorder(
                        RadialGradient(
                            colors: [scheme == .dark ? .white : KitTint.blue.color, .clear],
                            center: center,
                            startRadius: 0,
                            endRadius: 100
                        ), lineWidth: pixel
                    )
                } else {
                    outline.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.72), .clear, .black.opacity(0.36)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ), lineWidth: pixel
                    )
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}
