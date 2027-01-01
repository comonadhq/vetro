import Foundation
import SwiftUI

enum ClientLegalLinkKind: String, CaseIterable, Equatable, Identifiable, Sendable {
    case termsOfUse
    case privacyPolicy
    case help

    var id: String {
        rawValue
    }

    var title: LocalizedStringResource {
        switch self {
        case .termsOfUse:
            "Terms of Use"
        case .privacyPolicy:
            "Privacy Policy"
        case .help:
            "Get Help"
        }
    }

    var urlString: String {
        switch self {
        case .termsOfUse:
            "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
        case .privacyPolicy:
            "https://vetro.comonad.co.uk/privacy"
        case .help:
            "https://vetro.comonad.co.uk/support"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .termsOfUse:
            "legal.termsOfUse"
        case .privacyPolicy:
            "legal.privacyPolicy"
        case .help:
            "settings.help"
        }
    }
}

struct ClientLegalLink: Equatable, Identifiable, Sendable {
    let kind: ClientLegalLinkKind
    let title: LocalizedStringResource
    let url: URL

    var id: String {
        kind.id
    }

    var accessibilityIdentifier: String {
        kind.accessibilityIdentifier
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind && lhs.title.key == rhs.title.key && lhs.url == rhs.url
    }
}

enum ClientLegalLinks {
    static let sectionTitle: LocalizedStringResource = "Legal"

    static let upgradeSheetLinks: [ClientLegalLink] = links(for: [.termsOfUse, .privacyPolicy])
    static let securitySettingsLinks: [ClientLegalLink] = links(for: [.privacyPolicy])
    static let planSettingsLinks: [ClientLegalLink] = links(for: [.termsOfUse, .privacyPolicy])
    static let settingsHelpLinks: [ClientLegalLink] = links(for: [.help])

    static func links(for kinds: [ClientLegalLinkKind]) -> [ClientLegalLink] {
        kinds.compactMap { kind in
            guard let url = URL(string: kind.urlString) else {
                return nil
            }
            return ClientLegalLink(kind: kind, title: kind.title, url: url)
        }
    }
}

struct ClientLegalLinkRow: View {
    let link: ClientLegalLink

    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 52

    var body: some View {
        Link(destination: link.url) {
            HStack(spacing: KitMetrics.tileGap) {
                Text(link.title)
                    .foregroundStyle(KitPalette.standard.textPrimary.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "arrow.up.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(KitPalette.standard.textSecondary.color)
                    .accessibilityHidden(true)
            }
            .font(.body)
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(link.accessibilityIdentifier)
        .containerValue(\.kitDividerLeading, KitMetrics.rowInset)
    }
}
