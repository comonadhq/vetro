import AppKit
import SwiftUI

struct RemoteSetupCard<Content: View>: View {
    private let header: String?
    private let footer: String?
    private let content: Content

    init(header: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.header = header
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let header {
                Text(header)
                    .font(.headline)
                    .padding(.horizontal, 4)
            }
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6))
            )
            if let footer {
                Text(footer)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

struct RemoteSetupRowView<Trailing: View>: View {
    private let systemImage: String?
    private let glyphStyle: Color
    private let title: String
    private let subtitle: String?
    private let isSubtitleMonospaced: Bool
    private let trailing: Trailing

    init(
        systemImage: String? = nil,
        glyphStyle: Color = .secondary,
        title: String,
        subtitle: String? = nil,
        isSubtitleMonospaced: Bool = false,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.systemImage = systemImage
        self.glyphStyle = glyphStyle
        self.title = title
        self.subtitle = subtitle
        self.isSubtitleMonospaced = isSubtitleMonospaced
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(glyphStyle)
                    .frame(width: 28)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(isSubtitleMonospaced ? .callout.monospaced() : .callout)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.vertical, 10)
    }
}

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
