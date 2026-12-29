import SwiftUI

struct PairingReticle: View {
    let side: CGFloat
    @Environment(\.vetroOptics) private var optics
    @Environment(\.pixelLength) private var pixel

    var body: some View {
        ZStack {
            scales
            computer
            #if os(macOS)
                mark(width: side * 0.27)
                    .padding(side * 0.056)
                    .background(KitPalette.standard.canvas.color, in: .circle)
                    .offset(x: side * 0.24, y: side * 0.20)
            #else
                mark(width: side * 0.245)
                    .offset(y: -side * 0.026)
            #endif
        }
        .frame(width: side, height: side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var scales: some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let weight = max(pixel, radius / 85)
            let tint = KitTone.cobalt.color
            for quadrant in 0 ..< 4 {
                let angle = Double(quadrant) * 90
                for ring in [0.81, 0.91] {
                    let start = ring == 0.81 ? 12.0 : 4.0
                    var arc = Path()
                    arc.addArc(
                        center: .zero,
                        radius: radius * ring,
                        startAngle: .degrees(angle + start),
                        endAngle: .degrees(angle + 90 - start),
                        clockwise: false
                    )
                    context.stroke(arc, with: .color(tint.opacity(ring == 0.81 ? 0.34 : 0.19)), lineWidth: weight)
                }
            }
            let count = side > 72 ? 60 : 40
            for tick in 0 ..< count {
                let axis = tick.isMultiple(of: count / 4)
                let length = axis ? 0.19 : tick.isMultiple(of: 5) ? 0.085 : 0.04
                var line = Path()
                line.move(to: CGPoint(x: 0, y: radius * (0.99 - length)))
                line.addLine(to: CGPoint(x: 0, y: radius * 0.99))
                context.stroke(line, with: .color(tint.opacity(axis ? 0.9 : 0.45)), lineWidth: axis ? 1.3 : weight)
                context.rotate(by: .degrees(360 / Double(count)))
            }
        }
    }

    @ViewBuilder private var computer: some View {
        #if os(macOS)
            if let image = NSImage(named: NSImage.computerName) {
                Image(nsImage: image).resizable().scaledToFit().frame(width: side * 0.68, height: side * 0.68)
            } else {
                laptop
            }
        #else
            laptop
        #endif
    }

    private var laptop: some View {
        Image(systemName: "laptopcomputer")
            .resizable().scaledToFit().fontWeight(.regular)
            .foregroundStyle(KitPalette.standard.textPrimary.color)
            .frame(width: side * 0.66)
    }

    private func mark(width: CGFloat) -> some View {
        VetroMark()
            .frame(width: width, height: width * 0.74)
            .overlay {
                if optics.glass {
                    let shift = VetroMarkShape.refraction(at: width)
                    scales
                        .frame(width: width * 1.35, height: width * 1.35)
                        .offset(x: shift, y: width * 0.37)
                        .frame(width: width, height: width * 0.74)
                        .background(.white.opacity(0.036))
                        .clipShape(VetroMarkShape(pane: .lid))
                }
            }
    }
}
