import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct FirstMacPage: View {
    private static let widestPair: CGFloat = 880
    private static let widestColumn: CGFloat = 520

    let store: WorkspaceStore
    let isWide: Bool
    let onScan: (String?) -> Void

    var body: some View {
        if isWide {
            GeometryReader { proxy in
                ScrollView {
                    wide(isLandscape: proxy.size.width > proxy.size.height)
                        .padding(KitMetrics.rowInset)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        } else {
            KitScrollPage {
                FirstMacHeadline()
                steps
            }
        }
    }

    private func wide(isLandscape: Bool) -> some View {
        let layout = isLandscape
            ? AnyLayout(HStackLayout(spacing: 48))
            : AnyLayout(VStackLayout(spacing: KitMetrics.sectionSpacing))
        return layout {
            FirstMacHeadline(markWidth: isLandscape ? 132 : 96)
            VStack(spacing: 20) {
                steps
                FirstMacScanButton(onScan: onScan)
            }
        }
        .frame(maxWidth: isLandscape ? Self.widestPair : Self.widestColumn)
    }

    @ViewBuilder
    private var steps: some View {
        FirstScreenNotices(store: store)
        MacSetupCard(
            found: store.newNearbyMacs.map(\.serviceName),
            isSent: store.nearby.hasSentAddress,
            onSent: { isSent in
                if isSent { store.noteAddressSent(true) }
                store.askForLocalNetwork()
            },
            onScan: onScan
        )
        if store.nearby.access == .asking {
            LocalNetworkQuestionLine()
        }
    }
}

struct FirstMacScanButton: View {
    let onScan: (String?) -> Void

    var body: some View {
        KitPrimaryButton(title: "Scan the Code", systemImage: "qrcode.viewfinder") {
            onScan(nil)
        }
        .accessibilityIdentifier("lobby.scanButton")
    }
}

private struct FirstMacHeadline: View {
    var markWidth: CGFloat = 72

    var body: some View {
        VStack(spacing: 8) {
            VetroMark(open: 1, onDark: false)
                .frame(width: markWidth, height: markWidth * 272 / 384)
                .padding(.bottom, 10)
                .accessibilityHidden(true)
            Text("Control your Mac from here")
                .font(.title2.weight(.bold))
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            Text("Keep both on the same Wi-Fi for the setup.")
                .font(.subheadline)
                .foregroundStyle(palette.textSecondary.color)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, 4)
    }
}

struct LocalNetworkQuestionLine: View {
    var body: some View {
        KitFooter(text: "iOS now asks about your local network. Tap Allow, so this device can reach your Mac.")
            .accessibilityIdentifier("localNetwork.question")
    }
}

struct LocalNetworkOffCard: View {
    var body: some View {
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "wifi.exclamationmark", tint: .caution),
                title: "Vetro may not use your network",
                subtitle: "Turn on Local Network for Vetro, then come back."
            )
            .accessibilityElement(children: .combine)
            AppSettingsRow()
        }
    }
}

struct MacSetupCard: View {
    static let downloadAddress = "vetro.comonad.co.uk/mac"

    var found: [String] = []
    var isSent = false
    var onSent: (Bool) -> Void = { _ in }
    var onScan: (String?) -> Void = { _ in }

    @State private var showsSteps = false

    var body: some View {
        KitCard {
            if found.isEmpty || showsSteps {
                SetupStep(number: 1, isDone: isSent, title: "Open this address on your Mac") {
                    address
                }
                SetupStep(number: 2, title: "Follow the steps there") {
                    Text("Your Mac then shows a code. No code? Open Pair Device there.")
                        .foregroundStyle(palette.textSecondary.color)
                }
            } else {
                ForEach(found, id: \.self, content: foundRow)
                KitActionRow(title: "Set Up Another Mac") { showsSteps = true }
            }
        }
    }

    private func foundRow(_ name: String) -> some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .blue),
            title: "\(name) is ready",
            subtitle: "Open Pair Device in Vetro on that Mac, then scan its code.",
            action: { onScan(name) },
            trailing: { KitChevron() }
        )
        .accessibilityIdentifier("lobby.foundMac")
    }

    private var address: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: Self.downloadAddress)
                .fontWeight(.semibold)
                .foregroundStyle(palette.textPrimary.color)
                .textSelection(.enabled)
                .accessibilityLabel(Text("Web address \(Self.downloadAddress)"))
            Text(isSent ? "Sent. Open it on your Mac." : "Needs macOS 27.")
                .foregroundStyle(palette.textSecondary.color)
            SendToMacButton(address: Self.downloadAddress, onEnd: onSent)
        }
    }
}

private struct SetupStep<Content: View>: View {
    let number: Int
    var isDone = false
    let title: LocalizedStringResource
    @ViewBuilder let content: Content

    @ScaledMetric(relativeTo: .body) private var numberWidth: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isLargeText = dynamicTypeSize.isAccessibilitySize
        let layout = isLargeText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        layout {
            mark.frame(width: isLargeText ? nil : numberWidth, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(palette.textPrimary.color)
                content.font(.subheadline)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(KitMetrics.rowInset)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var mark: some View {
        if isDone {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(KitTint.green.color)
                .accessibilityLabel("Done")
        } else {
            Text(verbatim: String(format: "%02d", number))
                .font(.subheadline.monospaced().weight(.semibold))
                .foregroundStyle(palette.textAction.color)
                .accessibilityLabel(Text(verbatim: "\(number)"))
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
                    trailing: { KitChevron() }
                )
            }
        }
    }
}
