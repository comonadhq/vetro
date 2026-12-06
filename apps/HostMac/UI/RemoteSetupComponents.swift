import SwiftUI

struct PairingCodeTile: View {
    private static let codeSide: CGFloat = 248
    private static let markSide = codeSide * 0.24

    let qrURI: String

    static func codeImage(for qrURI: String) -> CGImage? {
        QRCodeRenderer.renderCGImage(from: qrURI, correctionLevel: .high)
    }

    var body: some View {
        ZStack {
            if let image = Self.codeImage(for: qrURI) {
                Image(decorative: image, scale: 1)
                    .interpolation(.none)
                    .resizable()
            }
            VetroMarkShape()
                .fill(Color.black)
                .padding(Self.markSide * 0.2)
                .frame(width: Self.markSide, height: Self.markSide)
                .background(Color.white, in: .rect(cornerRadius: Self.markSide * 0.22, style: .continuous))
        }
        .frame(width: Self.codeSide, height: Self.codeSide)
        .padding(20)
        .background(Color.white, in: .rect(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.black.opacity(0.08))
        )
        .accessibilityElement()
        .accessibilityLabel("Pairing code")
    }
}

private struct VetroMarkShape: Shape {
    private static let box = CGRect(x: 64, y: 138, width: 384, height: 272)

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width / Self.box.width, rect.height / Self.box.height)
        let origin = CGPoint(
            x: rect.midX - Self.box.width * scale / 2,
            y: rect.midY - Self.box.height * scale / 2
        )
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: origin.x + (x - Self.box.minX) * scale, y: origin.y + (y - Self.box.minY) * scale)
        }
        var path = Path()
        path.move(to: point(71, 152.4))
        path.addQuadCurve(to: point(80, 138), control: point(64, 138))
        path.addLine(to: point(177.7, 138))
        path.addQuadCurve(to: point(186.7, 143.6), control: point(184, 138))
        path.addLine(to: point(311.8, 401.4))
        path.addQuadCurve(to: point(306.4, 410), control: point(316, 410))
        path.addLine(to: point(199.8, 410))
        path.addQuadCurve(to: point(194.4, 406.6), control: point(196.1, 410))
        path.closeSubpath()
        path.move(to: point(334.3, 138))
        path.addQuadCurve(to: point(325.3, 143.6), control: point(328, 138))
        path.addLine(to: point(274.6, 248))
        path.addQuadCurve(to: point(274.6, 251.4), control: point(273.8, 249.7))
        path.addLine(to: point(330.2, 366))
        path.addQuadCurve(to: point(337.4, 366), control: point(333.8, 373.4))
        path.addLine(to: point(441, 152.4))
        path.addQuadCurve(to: point(432, 138), control: point(448, 138))
        path.closeSubpath()
        return path
    }
}

struct PairingTicketRing: View {
    let expiresAtUnixSeconds: Int64

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = Int64(context.date.timeIntervalSince1970)
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .stroke(.quaternary, lineWidth: 3)
                    Circle()
                        .trim(
                            from: 0,
                            to: pairingTicketFractionRemaining(
                                expiresAtUnixSeconds: expiresAtUnixSeconds,
                                nowUnixSeconds: now
                            )
                        )
                        .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 16, height: 16)
                Text("New code in \(max(0, expiresAtUnixSeconds - now)) s")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
    }
}
