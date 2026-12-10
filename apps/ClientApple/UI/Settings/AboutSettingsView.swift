import SwiftUI

private let palette = KitPalette.standard

struct AboutSettingsView: View {
    var content: AboutSettingsContent = .live()
    var onOpenThirdPartyNotices: () -> Void = {}
    @State private var selectedLicense: ThirdPartyNoticeEntry?

    var body: some View {
        KitScrollPage {
            VStack(spacing: 8) {
                Image("VetroMarkLight")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 56, height: 56)
                    .foregroundStyle(palette.textPrimary.color)
                    .accessibilityHidden(true)
                Text("Vetro")
                    .font(.title2.bold())
                    .foregroundStyle(palette.textPrimary.color)
                Text("Version \(content.version) (\(content.build))")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)

            KitSection(header: "Build") {
                KitValueRow(title: "Version", verbatimValue: content.version)
                KitValueRow(title: "Build", verbatimValue: content.build)
                KitValueRow(title: "Mode", verbatimValue: content.buildMode)
            }

            KitSection(header: "Open-Source Licenses") {
                ForEach(content.primaryLicenses) { entry in
                    KitRow(
                        verbatimTitle: entry.name,
                        verbatimSubtitle: entry.notice,
                        action: { selectedLicense = entry },
                        trailing: {
                            HStack(spacing: 6) {
                                Text(verbatim: entry.license)
                                    .font(.subheadline)
                                    .foregroundStyle(palette.textSecondary.color)
                                Image(systemName: "chevron.forward")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(palette.textSecondary.color)
                                    .accessibilityHidden(true)
                            }
                        }
                    )
                }
                KitRow(
                    title: "Third-Party Licenses",
                    subtitle: "Go runtime and linked open-source libraries",
                    action: onOpenThirdPartyNotices,
                    trailing: {
                        HStack(spacing: 6) {
                            Text(verbatim: "\(content.thirdPartyNotices.count)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(palette.textSecondary.color)
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(palette.textSecondary.color)
                                .accessibilityHidden(true)
                        }
                    }
                )
            }
        }
        .sheet(item: $selectedLicense) { entry in
            ThirdPartyNoticeDetailSheet(entry: entry, onClose: { selectedLicense = nil })
        }
    }
}
