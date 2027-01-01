import Foundation

enum PlanDisclosureCopy {
    static let cancelPath = "https://vetro.comonad.co.uk/terms#cancel"
    static let refundPath = "https://reportaproblem.apple.com"

    static var cancelURL: URL? {
        URL(string: cancelPath)
    }

    static var refundURL: URL? {
        URL(string: refundPath)
    }

    static func sentences(
        for offers: [PaymentOffer],
        plan: PlanDetails,
        style: PlanDateStyle
    ) -> [LocalizedStringResource] {
        var sentences: [LocalizedStringResource] = ["Vetro plan."]
        sentences += offers.map { sentence(for: $0, style: style) }
        if plan.isRenewingSubscription {
            sentences.append(goesOnLine)
        }
        if namesCancellation(for: offers, plan: plan) {
            sentences.append(cancelLine)
        }
        return sentences + [refundLine]
    }

    static func namesCancellation(for offers: [PaymentOffer], plan: PlanDetails) -> Bool {
        plan.hasSubscriptionToCancel || offers.contains { $0.productID == .personalYearly }
    }

    private static let goesOnLine: LocalizedStringResource = "Your yearly subscription goes on until you cancel it."
    private static let cancelLine: LocalizedStringResource = """
    Cancel the subscription any time in your Apple Account under Subscriptions, \
    or with Cancel Subscription in Vetro.
    """
    private static let refundLine: LocalizedStringResource =
        "Refunds are handled by Apple and do not affect your statutory rights."

    private static func sentence(for offer: PaymentOffer, style: PlanDateStyle) -> LocalizedStringResource {
        switch (offer.productID, offer.trial) {
        case let (.personalYearly, trial?):
            """
            Yearly subscription: \(offer.price) a year after \(trial.days) free days. \
            Your free days end on \(style.day(trial.firstPayment)). Unless you cancel at least 24 hours before then, \
            Apple charges the yearly price, and the subscription renews automatically every year until you cancel.
            """
        case (.personalYearly, nil):
            """
            Yearly subscription: \(offer.price) a year. \
            The subscription renews automatically every year until you cancel.
            """
        case (.personalLifetime, _):
            "One-time purchase: \(offer.price), paid once, never renews, no trial."
        }
    }
}
