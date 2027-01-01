import SwiftUI

private let palette = KitPalette.standard

struct WayDiagram: View {
    let way: MacWay
    let state: WayState

    @Environment(\.vetroOptics) private var optics
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / WayPlan.size.width, proxy.size.height / WayPlan.size.height)
            drawing(WayPlan(way), scale: scale)
                .frame(width: WayPlan.size.width * scale, height: WayPlan.size.height * scale)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .aspectRatio(WayPlan.size.width / WayPlan.size.height, contentMode: .fit)
        .frame(maxWidth: WayPlan.size.width)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(Text("\(way.name), between your Mac and your iPhone or iPad"))
        .accessibilityValue(Text(state.word))
    }

    private func drawing(_ plan: WayPlan, scale: CGFloat) -> some View {
        ZStack {
            WayHouse()
                .stroke(palette.textSecondary.color.opacity(optics.glass ? 0.45 : 1), lineWidth: 1.5 * scale)
                .placed(plan.house, scale: scale)
            mac(scale: scale).placed(plan.mac, scale: scale)
            ForEach(plan.rods, id: \.self) { height in
                rod(plan, height: height, scale: scale)
            }
            phone(scale: scale).placed(plan.phone, scale: scale)
            sign(scale: scale).position(x: plan.sign.x * scale, y: plan.sign.y * scale)
        }
    }

    private func mac(scale: CGFloat) -> some View {
        let isDark = scheme == .dark
        return RoundedRectangle(cornerRadius: 6 * scale, style: .continuous)
            .fill(LinearGradient(
                colors: isDark ? [.white, KitRGB(hex: 0xC7CEDB).color]
                    : [KitRGB(hex: 0x3B4050).color, KitRGB(hex: 0x0E0F12).color],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(isDark ? KitRGB(hex: 0xC7CEDB).color : KitRGB(hex: 0x0E0F12).color)
                    .frame(width: 76 * scale, height: 3.5 * scale)
                    .offset(y: 5.5 * scale)
            }
    }

    private func phone(scale: CGFloat) -> some View {
        let outline = RoundedRectangle(cornerRadius: 7 * scale, style: .continuous)
        return outline
            .fill(optics.glass ? Color.white.opacity(scheme == .dark ? 0.1 : 0.7) : palette.card.color)
            .overlay {
                outline.strokeBorder(phoneEdge, lineWidth: 1.5 * scale)
            }
            .overlay(alignment: .top) {
                Capsule()
                    .fill(palette.textSecondary.color)
                    .frame(width: 8 * scale, height: 2 * scale)
                    .padding(.top, 5 * scale)
            }
    }

    private var phoneEdge: LinearGradient {
        optics.glass
            ? LinearGradient(gradient: VetroPrism.light.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
            : LinearGradient(colors: [palette.textSecondary.color], startPoint: .top, endPoint: .bottom)
    }

    @ViewBuilder
    private func rod(_ plan: WayPlan, height: CGFloat, scale: CGFloat) -> some View {
        let line = WayRod(pieces: plan.pieces(state), height: height)
        switch state {
        case .works:
            line.stroke(KitTone.cobalt.color.opacity(0.2), style: .rod(8 * scale))
            line.stroke(KitTone.cobalt.color, style: .rod(2 * scale))
            light(plan, height: height, scale: scale)
        case .looking:
            line.stroke(KitTone.cobalt.color.opacity(optics.glass ? 0.4 : 1), style: .rod(2 * scale))
            light(plan, height: height, scale: scale)
        case .notSetUp:
            line.stroke(palette.textSecondary.color, style: .rod(2 * scale, dash: [1, 6 * scale]))
        case .broken:
            line.stroke(palette.textSecondary.color, style: .rod(2 * scale))
        }
    }

    @ViewBuilder
    private func light(_ plan: WayPlan, height: CGFloat, scale: CGFloat) -> some View {
        if optics.motion == .full {
            WayLight(returns: state == .looking)
                .placed(
                    CGRect(x: plan.rodStart, y: height - 2, width: plan.rodEnd - plan.rodStart, height: 4),
                    scale: scale
                )
                .id([AnyHashable(way), AnyHashable(state)])
        }
    }

    private func sign(scale: CGFloat) -> some View {
        Image(systemName: way.systemImage)
            .font(.system(size: 13 * scale, weight: .semibold))
            .foregroundStyle(signInk)
            .frame(width: 2 * WayPlan.signRadius * scale, height: 2 * WayPlan.signRadius * scale)
            .background(signFill, in: .circle)
            .overlay {
                Circle().strokeBorder(
                    state == .looking ? KitTone.cobalt.color : .clear,
                    lineWidth: 1.5 * scale
                )
            }
    }

    private var signInk: Color {
        switch state {
        case .works: .white
        case .looking: palette.textAction.color
        case .notSetUp, .broken: palette.textSecondary.color
        }
    }

    private var signFill: Color {
        switch state {
        case .works: KitButtonFill.action.color()
        case .looking: palette.card.color
        case .notSetUp, .broken: palette.badge.color
        }
    }
}

private struct WayRod: Shape {
    let pieces: [ClosedRange<CGFloat>]
    let height: CGFloat

    func path(in rect: CGRect) -> Path {
        let scale = rect.width / WayPlan.size.width
        var path = Path()
        for piece in pieces {
            path.move(to: CGPoint(x: piece.lowerBound * scale, y: height * scale))
            path.addLine(to: CGPoint(x: piece.upperBound * scale, y: height * scale))
        }
        return path
    }
}

private struct WayLight: View {
    let returns: Bool
    @State private var hasArrived = false

    var body: some View {
        GeometryReader { rod in
            let length = min(28, rod.size.width / 3)
            Capsule()
                .fill(LinearGradient(
                    colors: [.clear, KitRGB(hex: 0xBFE4FF).color, .white, .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                ))
                .frame(width: length)
                .offset(x: hasArrived ? rod.size.width : -length)
        }
        .clipped()
        .onAppear {
            let once = Animation.timingCurve(KitMotion.curve, duration: 0.9)
            let search = Animation.easeInOut(duration: 0.9).repeatForever(autoreverses: true)
            withAnimation(returns ? search : once) { hasArrived = true }
        }
    }
}

private extension StrokeStyle {
    static func rod(_ width: CGFloat, dash: [CGFloat] = []) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, dash: dash)
    }
}

private extension View {
    func placed(_ place: CGRect, scale: CGFloat) -> some View {
        frame(width: place.width * scale, height: place.height * scale)
            .position(x: place.midX * scale, y: place.midY * scale)
    }
}
