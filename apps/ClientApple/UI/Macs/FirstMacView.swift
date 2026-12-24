import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct FirstMacView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image("VetroMarkLight")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            Text("Control Your Mac from Here")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
        }
        .foregroundStyle(palette.textPrimary.color)
        .frame(maxWidth: .infinity)
        .padding(.top, 28)
        .padding(.bottom, 8)
    }
}

struct MacSetupCard: View {
    private static let downloadAddress = "vetro.comonad.co.uk/mac"
    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        KitSection(header: "Set Up Your Mac") {
            KitRow(
                glyph: KitRowGlyph(systemImage: "1.circle.fill", tint: .blue),
                title: "Get Vetro for Mac",
                subtitle: "Open this address on your Mac. It needs macOS 27."
            )
            addressRow
            KitRow(
                glyph: KitRowGlyph(systemImage: "2.circle.fill", tint: .blue),
                title: "Open Pair Device",
                subtitle: "Vetro for Mac then shows a code."
            )
        }
    }

    private var addressRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            address
            sendButton
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, textInset)
        .padding(.trailing, KitMetrics.rowInset)
        .padding(.top, 12)
        .containerValue(\.kitDividerLeading, textInset)
    }

    private var textInset: CGFloat {
        dynamicTypeSize.isAccessibilitySize
            ? KitMetrics.rowInset
            : KitMetrics.rowInset + tileSize + KitMetrics.tileGap
    }

    private var address: some View {
        Text(verbatim: Self.downloadAddress)
            .font(.callout.weight(.semibold))
            .foregroundStyle(palette.textPrimary.color)
            .textSelection(.enabled)
    }

    @ViewBuilder
    private var sendButton: some View {
        if let url = URL(string: "https://\(Self.downloadAddress)") {
            ShareLink(item: url) {
                Label("Send to Mac", systemImage: "square.and.arrow.up")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.textAction.color)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lobby.sendToMac")
        }
    }
}

struct NearbyMacsSection: View {
    let macs: [DiscoveredLocalHost]
    let onPair: (String) -> Void

    var body: some View {
        KitSection(header: "Found on This Network") {
            ForEach(macs, id: \.self) { mac in
                KitRow(
                    glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .blue),
                    verbatimTitle: mac.serviceName,
                    subtitle: "Tap, then scan the code on this Mac.",
                    action: { onPair(mac.serviceName) },
                    trailing: {
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(palette.textSecondary.color)
                            .accessibilityHidden(true)
                    }
                )
            }
        }
    }
}
