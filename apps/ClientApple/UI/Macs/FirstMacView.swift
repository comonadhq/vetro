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
    var body: some View {
        KitSection(header: "Set Up Your Mac") {
            KitRow(
                glyph: KitRowGlyph(systemImage: "1.circle.fill", tint: .blue),
                title: "Get Vetro for Mac",
                subtitle: "Install it on your Mac from the Vetro website. It needs macOS 27."
            )
            KitRow(
                glyph: KitRowGlyph(systemImage: "2.circle.fill", tint: .blue),
                title: "Open Pair Device",
                subtitle: "Vetro for Mac then shows a code."
            )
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
