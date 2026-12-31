import SwiftUI

struct VetroMarkShape: Shape {
    enum Pane { case both, base, lid }

    var pane = Pane.both
    var open: CGFloat = 1

    var animatableData: CGFloat {
        get { open }
        set { open = newValue }
    }

    fileprivate static let box = CGRect(x: 64, y: 138, width: 384, height: 272)

    static func refraction(at width: CGFloat) -> CGFloat {
        let paneThickness = 107.9 * width / box.width
        return 0.157 * paneThickness
    }

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.box.width, rect.height / Self.box.height)
        let origin = CGPoint(
            x: rect.midX - (Self.box.width / 2 - 26 * (1 - open)) * scale,
            y: rect.midY - Self.box.height * scale / 2
        )
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + (x - Self.box.minX) * scale, y: origin.y + (y - Self.box.minY) * scale)
        }
        var path = Path()
        if pane != .lid {
            path.move(to: point(71, 152.4))
            path.addQuadCurve(to: point(80, 138), control: point(64, 138))
            path.addLine(to: point(177.7, 138))
            path.addQuadCurve(to: point(186.7, 143.6), control: point(184, 138))
            path.addLine(to: point(311.8, 401.4))
            path.addQuadCurve(to: point(306.4, 410), control: point(316, 410))
            path.addLine(to: point(199.8, 410))
            path.addQuadCurve(to: point(194.4, 406.6), control: point(196.1, 410))
            path.closeSubpath()
        }
        if pane != .base {
            func lid(_ x: CGFloat, _ y: CGFloat, _ foldedX: CGFloat, _ foldedY: CGFloat) -> CGPoint {
                point(foldedX + (x - foldedX) * open, foldedY + (y - foldedY) * open)
            }
            path.move(to: lid(334.3, 138, 226, 138))
            path.addQuadCurve(to: lid(325.3, 143.6, 218, 151), control: lid(328, 138, 212, 138))
            path.addLine(to: lid(274.6, 248, 266, 250))
            path.addQuadCurve(to: lid(274.6, 251.4, 268, 254), control: lid(273.8, 249.7, 267, 252))
            path.addLine(to: lid(330.2, 366, 341, 405))
            path.addQuadCurve(to: lid(337.4, 366, 349, 410), control: lid(333.8, 373.4, 343, 410))
            path.addLine(to: lid(441, 152.4, 375, 410))
            path.addQuadCurve(to: lid(432, 138, 382, 398), control: lid(448, 138, 388, 410))
            path.addLine(to: lid(432, 138, 258, 143))
            path.addQuadCurve(to: lid(432, 138, 250, 138), control: lid(432, 138, 256, 138))
            path.closeSubpath()
        }
        return path
    }
}

struct VetroSeam: Shape {
    func path(in rect: CGRect) -> Path {
        let box = VetroMarkShape.box
        let scale = min(rect.width / box.width, rect.height / box.height)
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.midX + (x - box.midX) * scale, y: rect.midY + (y - box.midY) * scale)
        }
        var path = Path()
        path.move(to: point(256, 250))
        path.addLine(to: point(312.3, 366))
        return path
    }
}

struct VetroMark: View {
    var open: CGFloat = 1
    var onDark = false

    @Environment(\.vetroOptics) private var optics
    @Environment(\.colorScheme) private var scheme
    @Environment(\.pixelLength) private var pixel

    private var lightInk: Bool { onDark || scheme == .dark }

    var body: some View {
        ZStack {
            if optics.glass {
                let base = VetroMarkShape(pane: .base, open: open)
                let lid = VetroMarkShape(pane: .lid, open: open)
                base.fill(
                    LinearGradient(
                        colors: lightInk ? [.white, KitRGB(hex: 0xC7CEDB).color]
                            : [KitRGB(hex: 0x3B4050).color, KitRGB(hex: 0x0E0F12).color],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                lid.fill(reflection)
                lid.stroke(.white.opacity(lightInk ? 0.85 : 0.48), lineWidth: pixel)
            } else {
                VetroMarkShape(open: open).fill(lightInk ? Color.white : .black)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private var reflection: LinearGradient {
        let bright = lightInk ? Color.white : KitRGB(hex: 0x405E93).color
        let shade = KitRGB(hex: lightInk ? 0x829DCF : 0x142542).color
        return LinearGradient(
            stops: [
                .init(color: bright, location: 0.12),
                .init(color: shade, location: 0.51 + 0.08 * open),
                .init(color: bright, location: 0.52 + 0.08 * open),
                .init(color: shade, location: 0.94)
            ],
            startPoint: .topTrailing,
            endPoint: .bottom
        )
    }
}
