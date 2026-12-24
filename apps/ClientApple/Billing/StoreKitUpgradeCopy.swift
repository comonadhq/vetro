import Foundation

extension PlanState {
    var title: LocalizedStringResource {
        switch self {
        case .none:
            "No Plan"
        case .yearly:
            "Yearly"
        case .once:
            "Paid Once"
        }
    }

    var line: LocalizedStringResource {
        switch self {
        case .none:
            "No plan yet. You can pair a Mac and check the connection."
        case .yearly, .once:
            PersonalUpgradeCopy.subtitle
        }
    }
}

enum PurchaseOutcome: Equatable, Sendable {
    case unlocked
    case pending
    case userCancelled
    case failed(StoreKitPurchaseFailure)
}

enum PersonalUpgradeCopy {
    static let title: LocalizedStringResource = "Vetro"
    static let headline: LocalizedStringResource = "You need the Vetro plan to control your Mac."
    static let subtitle: LocalizedStringResource = "All your Macs, on iPhone and iPad"
    static let actionNeedsPlan: LocalizedStringResource =
        "You need the Vetro plan for this action. Open Vetro to see the price."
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
        [
            title,
            headline,
            subtitle,
            actionNeedsPlan,
            readOnlyNote,
            restoreLabel,
            pendingLabel,
            pricesUnavailable,
            noPlansForSale,
            retryLabel
        ]
            + ClientLegalLinks.upgradeSheetLinks.map(\.title)
            + StoreKitProductID.allCases.map(\.planSubtitle)
            + [PlanState.none, .yearly(endsAt: .distantFuture), .once].flatMap { [$0.title, $0.line] }
    }

    static var appStoreVisibleStrings: [String] {
        appStoreVisibleResources.map { String(localized: $0) }
    }
}
