import SwiftUI

extension View {
    func kitPillSurface(_ fill: Color) -> some View {
        modifier(KitPillSurface(fill: fill))
    }
}

private struct KitPillSurface: ViewModifier {
    let fill: Color

    @Environment(\.vetroOptics) private var optics

    func body(content: Content) -> some View {
        content
            .background {
                if !optics.glass {
                    Capsule().fill(fill)
                        .overlay(Capsule().strokeBorder(KitPalette.standard.textBarGlyph.color, lineWidth: 1))
                }
            }
            .glassEffect(optics.glass ? .regular.tint(fill).interactive() : .identity, in: .capsule)
            .pillHighlight()
            .contentShape(.capsule)
    }
}
