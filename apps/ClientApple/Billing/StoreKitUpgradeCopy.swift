import Foundation
import TransportCore

enum UpgradePromptReason: Equatable, Sendable {
    case additionalHost(includedHostName: String?)
    case deviceGroups
    case cloudflareTunnel
    case readOnlyHost(hostName: String)
    case manual

    init(_ denial: RouteDenial, includedHostName: String?) {
        switch denial {
        case .extraHost:
            self = .additionalHost(includedHostName: includedHostName)
        case .cloudflareTunnel:
            self = .cloudflareTunnel
        }
    }

    var headline: LocalizedStringResource {
        switch self {
        case let .additionalHost(includedHostName?):
            """
            Free includes 1 Mac on the local network or Tailscale. \
            Your included Mac is \(includedHostName). Vetro Personal adds unlimited Macs.
            """
        case .additionalHost(nil):
            "Free includes 1 Mac on the local network or Tailscale. Vetro Personal adds unlimited Macs."
        case .deviceGroups:
            "Organise Macs with Device Groups in Vetro Personal."
        case .cloudflareTunnel:
            """
            Your own Cloudflare Tunnel needs Vetro Personal. \
            Free still reaches 1 Mac on the local network or Tailscale.
            """
        case let .readOnlyHost(hostName):
            "\(hostName) is read-only. Free includes 1 Mac on the local network or Tailscale."
        case .manual:
            "Unlock unlimited Macs, Device Groups and your own Cloudflare Tunnel."
        }
    }
}

enum PurchaseOutcome: Equatable, Sendable {
    case unlocked(ClientSubscriptionTier)
    case pending
    case userCancelled
    case failed(StoreKitPurchaseFailure)
}

enum PersonalUpgradeCopy {
    static let title: LocalizedStringResource = "Vetro Personal"
    static let subtitle: LocalizedStringResource =
        "Control unlimited Macs, organise them into Device Groups and use your own Cloudflare Tunnel."
    static let readOnlyNote: LocalizedStringResource =
        "Your existing paired Macs are never deleted if a subscription ends."
    static let restoreLabel: LocalizedStringResource = "Restore Purchases"
    static let pendingLabel: LocalizedStringResource =
        "Purchase is pending approval. Your tier will update once approved."
    static let pricesUnavailable: LocalizedStringResource = "Prices are not available right now."
    static let noPlansForSale: LocalizedStringResource =
        "The App Store has no Vetro Personal plans for this country or region."
    static let retryLabel: LocalizedStringResource = "Try Again"

    static func appStoreCountryLine(
        countryCode: String?,
        locale: Locale = .autoupdatingCurrent
    ) -> LocalizedStringResource? {
        guard let countryCode, let country = locale.localizedString(forRegionCode: countryCode) else {
            return nil
        }
        return "App Store country or region: \(country)"
    }

    static var appStoreVisibleResources: [LocalizedStringResource] {
        [title, subtitle, readOnlyNote, restoreLabel, pendingLabel, pricesUnavailable, noPlansForSale, retryLabel]
            + ClientLegalLinks.upgradeSheetLinks.map(\.title)
            + StoreKitProductID.allCases.map(\.planSubtitle)
            + [UpgradePromptReason.additionalHost(includedHostName: nil), .deviceGroups, .cloudflareTunnel, .manual]
            .map(\.headline)
    }

    static var appStoreVisibleStrings: [String] {
        appStoreVisibleResources.map { String(localized: $0) }
    }
}
