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

    static func summary(
        yearlyPrice: String?,
        oncePrice: String?,
        trialEnds: Date?,
        style: PlanDateStyle
    ) -> LocalizedStringResource {
        switch (yearlyPrice, oncePrice, trialEnds) {
        case let (yearly?, once?, ends?):
            """
            Vetro plan. Yearly subscription: \(yearly) a year after 3 free days. \
            Your free days end on \(style.day(ends)). Unless you cancel at least 24 hours before then, \
            Apple charges the yearly price, and the subscription renews automatically every year until you cancel. \
            One-time purchase: \(once), paid once, never renews, no trial. \
            Cancel any time in your Apple Account under Subscriptions, or with Cancel Subscription in Vetro. \
            Refunds are handled by Apple and do not affect your statutory rights.
            """
        case let (yearly?, once?, nil):
            """
            Vetro plan. Yearly subscription: \(yearly) a year. \
            The subscription renews automatically every year until you cancel. \
            One-time purchase: \(once), paid once, never renews, no trial. \
            Cancel any time in your Apple Account under Subscriptions, or with Cancel Subscription in Vetro. \
            Refunds are handled by Apple and do not affect your statutory rights.
            """
        case let (nil, once?, _):
            """
            Vetro plan. One-time purchase: \(once), paid once, never renews, no trial. \
            Cancel any time in your Apple Account under Subscriptions, or with Cancel Subscription in Vetro. \
            Refunds are handled by Apple and do not affect your statutory rights.
            """
        case let (yearly?, nil, ends?):
            """
            Vetro plan. Yearly subscription: \(yearly) a year after 3 free days. \
            Your free days end on \(style.day(ends)). Unless you cancel at least 24 hours before then, \
            Apple charges the yearly price, and the subscription renews automatically every year until you cancel. \
            Cancel any time in your Apple Account under Subscriptions, or with Cancel Subscription in Vetro. \
            Refunds are handled by Apple and do not affect your statutory rights.
            """
        case let (yearly?, nil, nil):
            """
            Vetro plan. Yearly subscription: \(yearly) a year. \
            The subscription renews automatically every year until you cancel. \
            Cancel any time in your Apple Account under Subscriptions, or with Cancel Subscription in Vetro. \
            Refunds are handled by Apple and do not affect your statutory rights.
            """
        case (nil, nil, _):
            """
            Vetro plan. Cancel any time in your Apple Account under Subscriptions, \
            or with Cancel Subscription in Vetro. \
            Refunds are handled by Apple and do not affect your statutory rights.
            """
        }
    }
}
