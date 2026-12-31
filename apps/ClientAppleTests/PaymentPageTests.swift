import Foundation
import StoreKit
import Testing
@testable import VetroClient

private let london = calendar(in: "Europe/London", locale: "en_GB")
private let afternoon = date("2026-12-24T15:00:00Z")
private let trialEnd = date("2026-12-27T15:00:00Z")

private func calendar(in timeZone: String, locale: String) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: timeZone) ?? .gmt
    calendar.locale = Locale(identifier: locale)
    return calendar
}

private func date(_ text: String) -> Date {
    (try? Date(text, strategy: .iso8601)) ?? .distantPast
}

private func text(_ resource: LocalizedStringResource?, in language: String = "en-GB") -> String? {
    guard var resource else {
        return nil
    }
    resource.locale = Locale(identifier: language)
    return String(localized: resource)
}

struct PageCase: Sendable {
    var load: StoreProductLoad?
    let details: PlanDetails
    let state: PaymentPageState
}

struct DetailsCase: Sendable {
    let plan: PlanState
    var subscription: SubscriptionRecord?
    let details: PlanDetails
}

struct RenewalCase: Sendable {
    var state: Product.SubscriptionInfo.RenewalState?
    var willAutoRenew: Bool?
    let renewal: SubscriptionRecord.Renewal
}

@Suite("Payment Page")
struct PaymentPageTests {
    private static let trial = FreeTrial(period: DateComponents(day: 3), startingAt: afternoon, calendar: london)
    private static let yearlyWithTrial = PaymentOffer(
        productID: .personalYearly,
        name: "Vetro Yearly",
        price: "$24.99",
        trial: trial
    )
    private static let yearly = PaymentOffer(
        productID: .personalYearly,
        name: "Vetro Yearly",
        price: "$24.99",
        trial: nil
    )
    private static let once = PaymentOffer(
        productID: .personalLifetime,
        name: "Vetro One-Time",
        price: "$49.99",
        trial: nil
    )
    private static let load = StoreProductLoad.loaded(
        [
            StoreKitProductInfo(
                id: StoreKitProductID.personalLifetime.rawValue,
                displayName: "Vetro One-Time",
                displayPrice: "$49.99"
            ),
            StoreKitProductInfo(
                id: StoreKitProductID.personalYearly.rawValue,
                displayName: "Vetro Yearly",
                displayPrice: "$24.99",
                freeTrial: DateComponents(day: 3)
            )
        ],
        storefrontCountryCode: "USA"
    )

    @Test(
        "Each plan and each answer of the App Store gives one page [control:payment-page-states]",
        arguments: [
            PageCase(details: .none, state: .loading),
            PageCase(load: .failed(.offline), details: .none, state: .failed(.offline)),
            PageCase(
                load: .loaded([], storefrontCountryCode: nil),
                details: .none,
                state: .failed(.notForSale)
            ),
            PageCase(load: load, details: .none, state: .offers([yearlyWithTrial, once])),
            PageCase(load: load, details: .ended(afternoon), state: .offers([yearlyWithTrial, once])),
            PageCase(load: load, details: .trial(endsAt: trialEnd, renews: true), state: .offers([once])),
            PageCase(load: load, details: .yearly(endsAt: trialEnd, renews: false), state: .offers([once])),
            PageCase(
                load: load,
                details: .once(subscriptionRenewsAt: trialEnd),
                state: .cancelSubscription
            ),
            PageCase(
                details: .once(subscriptionRenewsAt: trialEnd),
                state: .cancelSubscription
            ),
            PageCase(load: load, details: .once(subscriptionRenewsAt: nil), state: .nothingToPay),
            PageCase(load: load, details: .paymentFailed(openUntil: nil), state: .fixPayment)
        ]
    )
    func eachPlanGivesOnePage(row: PageCase) {
        let state = PaymentPageState(load: row.load, details: row.details, now: afternoon, calendar: london)
        #expect(state == row.state)
    }

    @Test(
        "The sentence above the button names the amount, the day and the end of the free days [control:payment-charge]",
        arguments: [
            (
                yearlyWithTrial,
                "Start 3 Free Days",
                """
                First payment: $24.99 on 27 December 2026, then each year until you cancel. \
                To pay nothing, cancel at least 24 hours before.
                """
            ),
            (yearly, "Subscribe for $24.99 a Year", "You pay $24.99 today, then each year until you cancel."),
            (once, "Pay $49.99 Once", "You pay $49.99 today. It never renews.")
        ]
    )
    func chargeSentenceNamesTheAmountAndTheDay(offer: PaymentOffer, button: String, sentence: String) {
        let style = PlanDateStyle(locale: Locale(identifier: "en_GB"), calendar: london)
        #expect(text(offer.buttonTitle) == button)
        #expect(text(offer.chargeLine(style)) == sentence)
    }

    @Test("The German sentence keeps the amount and the day in their places")
    func germanSentenceKeepsTheAmountAndTheDay() {
        let berlin = calendar(in: "Europe/Berlin", locale: "de")
        let sentence = Self.yearlyWithTrial.chargeLine(PlanDateStyle(
            locale: Locale(identifier: "de"),
            calendar: berlin
        ))
        #expect(
            text(sentence, in: "de") == """
            Erste Zahlung: $24.99 am 27. Dezember 2026, danach jedes Jahr, bis du kündigst. \
            Um nichts zu zahlen, kündige mindestens 24 Stunden vorher.
            """
        )
    }

    @Test(
        "The price row names the free days in the singular and the plural",
        arguments: [(1, "1 free day first", "Start 1 Free Day"), (3, "3 free days first", "Start 3 Free Days")]
    )
    func priceRowNamesTheFreeDays(days: Int, terms: String, button: String) {
        let offer = PaymentOffer(
            productID: .personalYearly,
            name: "Vetro Yearly",
            price: "$24.99",
            trial: FreeTrial(period: DateComponents(day: days), startingAt: afternoon, calendar: london)
        )
        #expect(text(offer.priceLine) == "$24.99 a year")
        #expect(text(offer.termsLine) == terms)
        #expect(text(offer.buttonTitle) == button)
    }

    @Test(
        "The plan of the App Store and its subscription give the facts for the page [control:plan-details]",
        arguments: [
            DetailsCase(plan: .none, details: .none),
            DetailsCase(plan: .none, subscription: record(.stops, endsAt: afternoon), details: .ended(afternoon)),
            DetailsCase(plan: .none, subscription: record(.renews), details: .none),
            DetailsCase(plan: .yearly(endsAt: trialEnd), details: .yearly(endsAt: trialEnd, renews: true)),
            DetailsCase(
                plan: .yearly(endsAt: .distantFuture),
                subscription: record(.renews, isFreeTrial: true),
                details: .trial(endsAt: trialEnd, renews: true)
            ),
            DetailsCase(
                plan: .yearly(endsAt: .distantFuture),
                subscription: record(.stops, isFreeTrial: true),
                details: .trial(endsAt: trialEnd, renews: false)
            ),
            DetailsCase(
                plan: .yearly(endsAt: .distantFuture),
                subscription: record(.renews),
                details: .yearly(endsAt: trialEnd, renews: true)
            ),
            DetailsCase(
                plan: .yearly(endsAt: .distantFuture),
                subscription: record(.retriesPayment),
                details: .paymentFailed(openUntil: trialEnd)
            ),
            DetailsCase(
                plan: .yearly(endsAt: .distantFuture),
                subscription: record(.retriesPayment, isFreeTrial: true),
                details: .paymentFailed(openUntil: trialEnd)
            ),
            DetailsCase(
                plan: .none,
                subscription: record(.retriesPayment, endsAt: .distantPast),
                details: .paymentFailed(openUntil: nil)
            ),
            DetailsCase(
                plan: .yearly(endsAt: .distantFuture),
                subscription: record(.stops),
                details: .yearly(endsAt: trialEnd, renews: false)
            ),
            DetailsCase(plan: .once, details: .once(subscriptionRenewsAt: nil)),
            DetailsCase(plan: .once, subscription: record(.stops), details: .once(subscriptionRenewsAt: nil)),
            DetailsCase(plan: .once, subscription: record(.renews), details: .once(subscriptionRenewsAt: trialEnd)),
            DetailsCase(
                plan: .once,
                subscription: record(.retriesPayment, endsAt: .distantPast),
                details: .once(subscriptionRenewsAt: afternoon)
            )
        ]
    )
    func planAndSubscriptionGiveTheFacts(row: DetailsCase) {
        #expect(PlanDetails(row.plan, subscription: row.subscription, now: afternoon) == row.details)
    }

    @Test("After a failed payment, Plan leads to the button that restores [control:plan-restore-link]", arguments: [
        (SubscriptionRecord.Renewal.retriesPayment, VetroFunction?.some(.restorePurchases)),
        (.stops, nil)
    ])
    @MainActor
    func planLeadsToTheRestoreButton(renewal: SubscriptionRecord.Renewal, shown: VetroFunction?) async throws {
        let store = try await SessionPhone.start(hasPlan: false).store
        await store.refreshEntitlement()
        store.payment.subscription = Self.record(renewal, endsAt: .distantPast)
        store.openPlanPageAfterSettings()
        #expect(store.isPlanPagePresented)
        #expect(store.shownFunction == shown)
    }

    private static func record(
        _ renewal: SubscriptionRecord.Renewal,
        endsAt: Date = trialEnd,
        isFreeTrial: Bool = false
    ) -> SubscriptionRecord {
        SubscriptionRecord(endsAt: endsAt, isFreeTrial: isFreeTrial, renewal: renewal)
    }

    @Test(
        "A subscription with an unknown renewal counts as one that renews",
        arguments: [
            RenewalCase(renewal: .renews),
            RenewalCase(state: .subscribed, willAutoRenew: true, renewal: .renews),
            RenewalCase(state: .subscribed, willAutoRenew: false, renewal: .stops),
            RenewalCase(state: .inGracePeriod, willAutoRenew: true, renewal: .retriesPayment),
            RenewalCase(state: .inBillingRetryPeriod, renewal: .retriesPayment),
            RenewalCase(state: .expired, willAutoRenew: true, renewal: .stops),
            RenewalCase(state: .revoked, willAutoRenew: true, renewal: .stops)
        ]
    )
    func unknownRenewalCountsAsRenewal(row: RenewalCase) {
        #expect(SubscriptionRecord.Renewal(state: row.state, willAutoRenew: row.willAutoRenew) == row.renewal)
    }

    @Test(
        "Each error of the App Store gives one failure with a next step [control:payment-failures]",
        arguments: [
            (StoreKitError.networkError(URLError(.notConnectedToInternet)), .offline),
            (URLError(.notConnectedToInternet), .offline),
            (StoreKitError.networkError(URLError(.timedOut)), .noAnswer),
            (Product.PurchaseError.purchaseNotAllowed, .purchasesOff),
            (Product.PurchaseError.productUnavailable, .notForSale),
            (StoreKitError.notAvailableInStorefront, .notForSale),
            (StoreFailure.unverified, .unverified),
            (StoreKitError.unknown, .noAnswer)
        ] as [(any Error, StoreFailure)]
    )
    func eachStoreErrorGivesOneFailure(error: any Error, failure: StoreFailure) {
        #expect(StoreFailure(error) == failure)
    }

    @Test("The plan summary names StoreKit prices, the trial end date, cancel and refund rights")
    func planSummaryNamesPricesTrialEndCancelAndRefunds() {
        let style = PlanDateStyle(locale: Locale(identifier: "en_GB"), calendar: london)
        let withTrial = text(
            PlanDisclosureCopy.summary(
                yearlyPrice: "$24.99",
                oncePrice: "$49.99",
                trialEnds: trialEnd,
                style: style
            )
        )
        #expect(withTrial?.contains("Yearly subscription: $24.99 a year after 3 free days") == true)
        #expect(withTrial?.contains("Your free days end on 27 December 2026") == true)
        #expect(withTrial?.contains("One-time purchase: $49.99, paid once, never renews, no trial") == true)
        #expect(withTrial?.contains("Cancel Subscription in Vetro") == true)
        #expect(withTrial?.contains("do not affect your statutory rights") == true)
        #expect(PlanDisclosureCopy.cancelPath == "https://vetro.comonad.co.uk/terms#cancel")
        #expect(PlanDisclosureCopy.refundPath == "https://reportaproblem.apple.com")
    }

    @Test("No text of the payment page names an old price, a free version or the self-build")
    func paymentTextsNameNoOldOffer() {
        let style = PlanDateStyle()
        let plans: [PlanDetails] = [
            .unanswered, .none, .ended(afternoon), .trial(endsAt: trialEnd, renews: true), .trial(
                endsAt: trialEnd,
                renews: false
            ),
            .yearly(endsAt: trialEnd, renews: true), .yearly(endsAt: trialEnd, renews: false),
            .once(subscriptionRenewsAt: nil), .once(subscriptionRenewsAt: trialEnd),
            .paymentFailed(openUntil: trialEnd), .paymentFailed(openUntil: nil)
        ]
        let offers = [Self.yearlyWithTrial, Self.yearly, Self.once]
        let failures: [StoreFailure] = [.offline, .noAnswer, .purchasesOff, .notForSale, .unverified]
        let resources = plans.flatMap { [$0.title, $0.line(style), $0.pageLine(style)] }
            + offers.flatMap { [$0.priceLine, $0.buttonTitle, $0.chargeLine(style)] }
            + failures.map(\.message)
            + [PersonalUpgradeCopy.actionNeedsPlan, PersonalUpgradeCopy.pendingLabel]
        let forbidden = ["15.99", "39.99", "personal", "tunnel", "free version", "self-build", "self-built", "github"]

        for copy in resources.compactMap({ text($0) }) {
            #expect(forbidden.allSatisfy { !copy.lowercased().contains($0) }, "\(copy)")
        }
    }
}
