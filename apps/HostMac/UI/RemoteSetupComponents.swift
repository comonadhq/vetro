import SwiftUI

private let palette = KitPalette.standard

struct PairingCodeTile: View {
    static let outerSide = codeSide + 2 * inset
    private static let codeSide: CGFloat = 268
    private static let inset: CGFloat = 16
    private static let markSide = codeSide * 0.24

    let qrURI: String
    var label = "Pairing code"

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
        .padding(Self.inset)
        .background(Color.white, in: outline)
        .overlay(outline.strokeBorder(Color.black.opacity(0.08)))
        .overlay(alignment: .top) { VetroPrismEdge(outline: outline) }
        .accessibilityElement()
        .accessibilityLabel(label)
    }
}
