import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct PairingCodeTile: View {
    private static let codeSide: CGFloat = 248
    private static let markSide = codeSide * 0.24

    let qrURI: String

    private var outline: RoundedRectangle {
        RoundedRectangle(cornerRadius: KitRadius.panel, style: .continuous)
    }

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
        .background(Color.white, in: outline)
        .overlay(outline.strokeBorder(Color.black.opacity(0.08)))
        .overlay(alignment: .top) { VetroPrismEdge(outline: outline) }
        .accessibilityElement()
        .accessibilityLabel("Pairing code")
    }
}

struct PairingTicketRing: View {
    let ticket: PairingTicket

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let secondsLeft = ticket.secondsLeft(nowUnixSeconds: Int64(context.date.timeIntervalSince1970))
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .stroke(palette.badge.color, lineWidth: 3)
                    Circle()
                        .trim(
                            from: 0,
                            to: pairingTicketFractionRemaining(secondsLeft: secondsLeft)
                        )
                        .stroke(palette.textAction.color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 16, height: 16)
                Text("New code in \(secondsLeft) s")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
    }
}
