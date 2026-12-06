import SwiftUI

struct PairingCodeTile: View {
    let qrURI: String

    var body: some View {
        if let image = QRCodeRenderer.renderCGImage(from: qrURI) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 232, height: 232)
                .padding(18)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.08))
                )
                .accessibilityLabel("Pairing code")
        }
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
