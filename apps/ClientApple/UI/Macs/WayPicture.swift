import SwiftUI

private let palette = KitPalette.standard

enum PicturedWay: Sendable {
    case wifi
    case tailscale
}

struct WayPicture: View {
    let way: PicturedWay
    let isReady: Bool

    private static let size = CGSize(width: 220, height: 74)

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / Self.size.width, size.height / Self.size.height)
            context.scaleBy(x: scale, y: scale)
            context.stroke(house, with: .color(palette.divider.color), style: line(2))
            context.fill(mac, with: .color(palette.textPrimary.color))
            context.fill(macScreen, with: .color(palette.canvas.color.opacity(0.28)))
            context.fill(phone, with: .color(palette.card.color))
            context.stroke(phone, with: .color(ink), style: line(1.5))
            context.stroke(rod, with: .color(ink), style: isReady ? line(3) : line(3, dash: [2, 7]))
            if isReady {
                context.fill(Path(ellipseIn: CGRect(x: lightX - 5, y: 45, width: 10, height: 10)), with: .color(ink))
            }
        }
        .aspectRatio(Self.size.width / Self.size.height, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityHidden(true)
    }

    private var ink: Color {
        isReady ? KitTone.cobalt.color : palette.textSecondary.color
    }

    private var phoneX: CGFloat {
        way == .wifi ? 154 : 184
    }

    private var lightX: CGFloat {
        (92 + phoneX - 4) / 2
    }

    private func line(_ width: CGFloat, dash: [CGFloat] = []) -> StrokeStyle {
        StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: dash)
    }

    private var house: Path {
        let (roof, wall): (CGFloat, CGFloat) = way == .wifi ? (110, 206) : (63, 112)
        return Path { path in
            path.addLines([
                CGPoint(x: 14, y: 66), CGPoint(x: 14, y: 30), CGPoint(x: roof, y: way == .wifi ? 6 : 14),
                CGPoint(x: wall, y: 30), CGPoint(x: wall, y: 66)
            ])
        }
    }

    private var mac: Path {
        Path(roundedRect: CGRect(x: 38, y: 34, width: 50, height: 32), cornerRadius: 4)
    }

    private var macScreen: Path {
        Path(roundedRect: CGRect(x: 42, y: 38, width: 42, height: 24), cornerRadius: 2)
    }

    private var phone: Path {
        Path(roundedRect: CGRect(x: phoneX, y: 30, width: 20, height: 36), cornerRadius: 5)
    }

    private var rod: Path {
        Path { path in
            path.move(to: CGPoint(x: 92, y: 50))
            path.addLine(to: CGPoint(x: phoneX - 4, y: 50))
        }
    }
}
