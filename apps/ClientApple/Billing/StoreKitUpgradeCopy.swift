import Foundation

struct PlanDateStyle {
    var locale = Locale.autoupdatingCurrent
    var calendar = Calendar.autoupdatingCurrent

    func day(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(
                date: .long,
                time: .omitted,
                locale: locale,
                calendar: calendar,
                timeZone: calendar.timeZone
            )
        )
    }
}

extension PlanDetails {
    var title: LocalizedStringResource {
        switch self {
        case .unanswered:
            "Checking"
        case .none, .ended, .paymentFailed(nil):
            "No Plan"
        case .trial:
            "Free Days"
        case .yearly, .paymentFailed(_?):
            "Yearly"
        case .once:
            "Paid Once"
        }
    }

    func line(_ style: PlanDateStyle) -> LocalizedStringResource {
        switch self {
        case .unanswered:
            PlanWait.text
        case .none:
            "No plan yet. You can pair a Mac and check the connection."
        case let .ended(date):
            "Your plan ended on \(style.day(date)). Your Macs stay paired."
        case let .trial(endsAt, true):
            "Your free days end on \(style.day(endsAt)). Then the yearly payment starts."
        case let .trial(endsAt, false):
            "Your free days end on \(style.day(endsAt)). You pay nothing."
        case let .yearly(endsAt, true):
            "Your plan renews on \(style.day(endsAt))."
        case let .yearly(endsAt, false):
            "Your plan ends on \(style.day(endsAt))."
        case let .paymentFailed(openUntil?):
            """
            The App Store could not take your payment. Your plan stays open until \(style.day(openUntil)). \
            Update your payment method, or cancel.
            """
        case .paymentFailed(nil):
            "The App Store could not take your payment and tries again. Update your payment method, or cancel."
        case .once(nil):
            "You paid once. Your plan never renews."
        case let .once(renewsAt?):
            """
            You paid once, but your subscription still renews on \(style.day(renewsAt)). \
            Cancel it to stop a second payment.
            """
        }
    }

    var subscriptionLabel: LocalizedStringResource {
        hasRenewingSubscription ? PersonalUpgradeCopy.cancelLabel : PersonalUpgradeCopy.manageLabel
    }

    func pageLine(_ style: PlanDateStyle) -> LocalizedStringResource {
        [.none, .unanswered].contains(self) ? PersonalUpgradeCopy.pageTitle : line(style)
    }
}

extension PaymentOffer {
    var priceLine: LocalizedStringResource {
        switch productID {
        case .personalYearly:
            "\(price) a year"
        case .personalLifetime:
            "\(price) once"
        }
    }

    var termsLine: LocalizedStringResource? {
        switch productID {
        case .personalYearly:
            trial.map { "\($0.days) free days first" }
        case .personalLifetime:
            "One payment, no renewal"
        }
    }

    var buttonTitle: LocalizedStringResource {
        switch (productID, trial) {
        case let (.personalYearly, trial?):
            "Start \(trial.days) Free Days"
        case (.personalYearly, nil):
            "Subscribe for \(price) a Year"
        case (.personalLifetime, _):
            "Pay \(price) Once"
        }
    }

    func chargeLine(_ style: PlanDateStyle) -> LocalizedStringResource {
        switch (productID, trial) {
        case let (.personalYearly, trial?):
            """
            First payment: \(price) on \(style.day(trial.firstPayment)), then each year until you cancel. \
            To pay nothing, cancel at least 24 hours before.
            """
        case (.personalYearly, nil):
            "You pay \(price) today, then each year until you cancel."
        case (.personalLifetime, _):
            "You pay \(price) today. It never renews."
        }
    }
}

extension RestoreOutcome {
    var message: LocalizedStringResource? {
        switch self {
        case .restored, .userCancelled:
            nil
        case .nothingFound:
            "No purchase found. Check that this device uses the Apple Account that paid, then try again."
        case .nothingElse:
            "This Apple Account has no other purchase."
        case let .failed(failure):
            failure.message
        }
    }
}

enum PersonalUpgradeCopy {
    static let title: LocalizedStringResource = "Vetro"
    static let headline: LocalizedStringResource = "You need the Vetro plan to control your Mac."
    static let pageTitle: LocalizedStringResource = "Your Mac, wherever you are."
    static let actionNeedsPlan: LocalizedStringResource =
        "You need the Vetro plan for this action. Open Vetro to see the price."
    static let readOnlyNote: LocalizedStringResource =
        "Your existing paired Macs are never deleted if a subscription ends."
    static let loadingLabel: LocalizedStringResource = "Loading prices..."
    static let retryLabel: LocalizedStringResource = "Try Again"
    static let restoreLabel: LocalizedStringResource = "Restore Purchases"
    static let pendingLabel: LocalizedStringResource =
        "Your purchase waits for approval. After the approval, it starts by itself."
    static let seePricesLabel: LocalizedStringResource = "See Prices"
    static let payOnceLabel: LocalizedStringResource = "Pay Once Instead"
    static let manageLabel: LocalizedStringResource = "Manage Subscription"
    static let cancelLabel: LocalizedStringResource = "Cancel Subscription"
    static let managementDidNotOpen: LocalizedStringResource =
        "The subscription page did not open. In Settings, tap your name, then Subscriptions."

    static func appStoreCountryLine(
        countryCode: String?,
        locale: Locale = .autoupdatingCurrent
    ) -> LocalizedStringResource? {
        guard let countryCode, let country = locale.localizedString(forRegionCode: countryCode) else {
            return nil
        }
        return "App Store country or region: \(country)"
    }
}
