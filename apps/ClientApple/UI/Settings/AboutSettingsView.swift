import SwiftUI

private let palette = KitPalette.standard

struct AboutSettingsView: View {
    var content: AboutSettingsContent = .live()
    @State private var selectedLicense: OpenSourceLicenseEntry?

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
                KitValueRow(title: "Version", value: content.version)
                KitValueRow(title: "Build", value: content.build)
                KitValueRow(title: "Mode", value: content.buildMode)
            }

            KitSection(header: "Open-Source Licenses") {
                ForEach(content.licenses) { entry in
                    KitRow(
                        title: entry.name,
                        subtitle: entry.notice,
                        action: { selectedLicense = entry },
                        trailing: {
                            HStack(spacing: 6) {
                                Text(entry.license)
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
            }
        }
        .sheet(item: $selectedLicense) { entry in
            KitSheet(
                title: entry.name,
                subtitle: entry.license,
                onClose: { selectedLicense = nil },
                content: {
                    KitScrollPage {
                        KitCard {
                            Text(entry.licenseText)
                                .font(.footnote)
                                .foregroundStyle(palette.textPrimary.color)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(KitMetrics.rowInset)
                        }
                    }
                }
            )
        }
    }
}
