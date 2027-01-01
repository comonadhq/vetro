import SwiftUI

private let palette = KitPalette.standard

struct SetupMirrorDrawing: View {
    let isControlled: Bool

    @Environment(\.vetroOptics) private var optics
    @Environment(\.colorScheme) private var scheme

    private enum Corner {
        static let mac: CGFloat = 12
        static let screen: CGFloat = 7
        static let phone: CGFloat = 15
        static let window: CGFloat = 5
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            mac
                .padding(.trailing, 74)
                .padding(.bottom, 18)
            phone
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private var mac: some View {
        let isDark = scheme == .dark
        let body = isDark ? KitRGB(hex: 0xC7CEDB).color : KitRGB(hex: 0x1B1E27).color
        return VStack(spacing: 0) {
            desktop(windowWidth: 128)
                .frame(width: 246, height: 150)
                .clipShape(.rect(cornerRadius: Corner.screen, style: .continuous))
                .overlay {
                    if isControlled {
                        travel(x: 40, y: 20) {
                            Image(systemName: "cursorarrow")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        }
                    }
                }
                .padding(8)
                .background(body, in: .rect(cornerRadius: Corner.mac, style: .continuous))
            Capsule()
                .fill(body)
                .frame(width: 310, height: 7)
        }
    }

    private var phone: some View {
        let outline = RoundedRectangle(cornerRadius: Corner.phone, style: .continuous)
        return VStack(spacing: 0) {
            desktop(windowWidth: 50)
                .frame(height: 58)
                .padding(.top, 12)
            Rectangle()
                .fill(palette.badge.color)
                .overlay {
                    if isControlled {
                        travel(x: 15, y: 9) {
                            Circle()
                                .fill(KitTone.cobalt.color.opacity(0.25))
                                .overlay { Circle().strokeBorder(KitTone.cobalt.color, lineWidth: 2) }
                                .frame(width: 24, height: 24)
                        }
                    }
                }
        }
        .frame(width: 84, height: 168)
        .background(palette.card.color)
        .clipShape(outline)
        .overlay {
            outline.strokeBorder(
                LinearGradient(
                    gradient: VetroPrism.light.gradient,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 2.5
            )
        }
        .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.18), radius: 14, y: 6)
    }

    private func desktop(windowWidth: CGFloat) -> some View {
        LinearGradient(
            colors: [KitRGB(hex: 0x1D2F66).color, KitRGB(hex: 0x2F6FE4).color, KitRGB(hex: 0xBFE4FF).color],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay { window(width: windowWidth) }
    }

    private func window(width: CGFloat) -> some View {
        let unit = width / 32
        return VStack(alignment: .leading, spacing: 2 * unit) {
            RoundedRectangle(cornerRadius: unit)
                .fill(KitRGB(hex: 0xBFE4FF).color)
                .frame(height: 7 * unit)
            ForEach([20, 24, 14], id: \.self) { length in
                Capsule()
                    .fill(KitRGB(hex: length == 20 ? 0x2F6FE4 : 0xC7CEDB).color)
                    .frame(width: CGFloat(length) * unit, height: 1.5 * unit)
            }
        }
        .padding(3 * unit)
        .frame(width: width, alignment: .leading)
        .background(.white, in: .rect(cornerRadius: min(Corner.window, 1.5 * unit), style: .continuous))
    }

    @ViewBuilder
    private func travel(x: CGFloat, y: CGFloat, @ViewBuilder content: () -> some View) -> some View {
        if optics.motion == .full {
            content().phaseAnimator([-1, 1] as [CGFloat]) { mark, side in
                mark.offset(x: side * x, y: side * y)
            } animation: { _ in
                .easeInOut(duration: 1.8)
            }
        } else {
            content().offset(x: x / 2, y: y / 2)
        }
    }
}
