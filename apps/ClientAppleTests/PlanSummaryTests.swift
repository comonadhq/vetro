import Foundation
import Testing
@testable import VetroClient

private let afternoon = date("2026-12-24T15:00:00Z")
private let trialEnd = date("2026-12-27T15:00:00Z")
private let london: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/London") ?? .gmt
    calendar.locale = Locale(identifier: "en_GB")
    return calendar
}()

private func date(_ text: String) -> Date {
    (try? Date(text, strategy: .iso8601)) ?? .distantPast
}

private func text(_ resource: LocalizedStringResource, in language: String = "en-GB") -> String {
    var resource = resource
    resource.locale = Locale(identifier: language)
    return String(localized: resource)
}

private func yearly(freeDays: Int?) -> PaymentOffer {
    PaymentOffer(
        productID: .personalYearly,
        name: "Vetro Yearly",
        price: "$24.99",
        monthlyPrice: "$2.08",
        trial: freeDays.flatMap { FreeTrial(period: DateComponents(day: $0), startingAt: afternoon, calendar: london) }
    )
}

private let once = PaymentOffer(productID: .personalLifetime, name: "Vetro One-Time", price: "$49.99", trial: nil)

struct SummaryCase: Sendable {
    let offers: [PaymentOffer]
    let plan: PlanDetails
    let sentences: [String]
}

@Suite("Plan summary of the payment page")
struct PlanSummaryTests {
    private static let refunds = "Refunds are handled by Apple and do not affect your statutory rights."
    private static let goesOn = "Your yearly subscription goes on until you cancel it."
    private static let cancel = """
    Cancel the subscription any time in your Apple Account under Subscriptions, or with Cancel Subscription in Vetro.
    """
    private static let paidOnce = "One-time purchase: $49.99, paid once, never renews, no trial."
    private static let freeDays = """
    Yearly subscription: $24.99 a year after 3 free days. Your free days end on 27 December 2026. \
    Unless you cancel at least 24 hours before then, Apple charges the yearly price, \
    and the subscription renews automatically every year until you cancel.
    """
    private static let noFreeDays = """
    Yearly subscription: $24.99 a year. The subscription renews automatically every year until you cancel.
    """

    @Test(
        "The plan summary names only what this person can buy and cancel [control:client-plan-summary]",
        arguments: [
            SummaryCase(
                offers: [yearly(freeDays: 3), once],
                plan: .none,
                sentences: [freeDays, paidOnce, cancel, refunds]
            ),
            SummaryCase(
                offers: [yearly(freeDays: nil), once],
                plan: .ended(afternoon),
                sentences: [noFreeDays, paidOnce, cancel, refunds]
            ),
            SummaryCase(offers: [once], plan: .none, sentences: [paidOnce, refunds]),
            SummaryCase(
                offers: [once],
                plan: .trial(endsAt: trialEnd, renews: true),
                sentences: [paidOnce, goesOn, cancel, refunds]
            ),
            SummaryCase(offers: [once], plan: .yearly(endsAt: trialEnd, renews: false), sentences: [paidOnce, refunds]),
            SummaryCase(offers: [], plan: .paymentFailed(openUntil: trialEnd), sentences: [cancel, refunds]),
            SummaryCase(offers: [], plan: .once(subscriptionRenewsAt: nil), sentences: [refunds])
        ]
    )
    func planSummaryFitsThePlan(row: SummaryCase) {
        let style = PlanDateStyle(locale: Locale(identifier: "en_GB"), calendar: london)
        let sentences = PlanDisclosureCopy.sentences(for: row.offers, plan: row.plan, style: style)
        let isCancelNamed = PlanDisclosureCopy.namesCancellation(for: row.offers, plan: row.plan)
        #expect(isCancelNamed == row.sentences.contains(Self.cancel))
        #expect(sentences.map { text($0) } == ["Vetro plan."] + row.sentences)
    }

    @Test(
        "Each language names the real button to cancel and the free days of the App Store",
        arguments: [
            ("en-GB", "1 free day."), ("de", "1 kostenlosen Tag."), ("es", "1 día gratis."), ("fr", "1 jour gratuit."),
            ("it", "1 giorno gratis."), ("ja", "1日間の無料期間"), ("ko", "1일 무료"), ("pt-BR", "1 dia grátis."),
            ("zh-Hans", "1 天免费")
        ]
    )
    func planSummaryNamesTheRealButton(language: String, freeDays: String) {
        let style = PlanDateStyle(locale: Locale(identifier: language), calendar: london)
        let sentences = PlanDisclosureCopy.sentences(for: [yearly(freeDays: 1)], plan: .none, style: style)
            .map { text($0, in: language) }
        let button = text(PersonalUpgradeCopy.cancelLabel, in: language)
        #expect(sentences.count == 4)
        #expect(sentences[2].contains(button), "\(sentences[2]) has no \(button)")
        #expect(sentences[1].contains("$24.99") && sentences[1].contains(freeDays), "\(sentences[1])")
        #expect(!sentences[1].contains("%"))
        #expect(PlanDisclosureCopy.cancelPath == "https://vetro.comonad.co.uk/terms#cancel")
        #expect(PlanDisclosureCopy.refundPath == "https://reportaproblem.apple.com")
    }

    @Test(
        "Only the UK page gives the facts that the UK rules ask for [control:client-plan-uk]",
        arguments: ["en-GB", "de", "es", "fr", "it", "ja", "ko", "pt-BR", "zh-Hans"]
    )
    func ukPageNamesWhatTheRulesAskFor(language: String) throws {
        for freeDays in [3, nil] {
            let offers = [yearly(freeDays: freeDays), once]
            let sentences = PlanDisclosureCopy.ukSentences(for: offers, countryCode: "GBR")
                .map { text($0, in: language) }
            try #require(sentences.count == 3)
            #expect(sentences[0].contains("$2.08") && sentences[0].contains("$24.99"))
            for number in ["30", "40", "5", "10"] {
                #expect(sentences[1].contains(number), "\(sentences[1])")
            }
            #expect(sentences[2].contains("14") && sentences[2].contains("5"))
            #expect(sentences.allSatisfy { !$0.contains("%") })
            #expect(PlanDisclosureCopy.ukSentences(for: offers, countryCode: "USA").isEmpty)
            #expect(PlanDisclosureCopy.ukSentences(for: offers, countryCode: nil).isEmpty)
        }
        #expect(PlanDisclosureCopy.ukSentences(for: [once], countryCode: "GBR").isEmpty)
    }
}
