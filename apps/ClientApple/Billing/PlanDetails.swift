import Foundation
import StoreKit

struct SubscriptionRecord: Equatable, Sendable {
    enum Renewal: Equatable, Sendable {
        case renews
        case retriesPayment
        case stops
    }

    let endsAt: Date
    let isFreeTrial: Bool
    let renewal: Renewal
}

extension SubscriptionRecord.Renewal {
    init(state: Product.SubscriptionInfo.RenewalState?, willAutoRenew: Bool?) {
        switch state {
        case .expired, .revoked:
            self = .stops
        case .inGracePeriod, .inBillingRetryPeriod:
            self = willAutoRenew == false ? .stops : .retriesPayment
        default:
            self = willAutoRenew == false ? .stops : .renews
        }
    }
}

enum PlanDetails: Equatable, Sendable {
    case unanswered
    case none
    case ended(Date)
    case trial(endsAt: Date, renews: Bool)
    case yearly(endsAt: Date, renews: Bool)
    case paymentFailed(openUntil: Date?)
    case once(subscriptionRenewsAt: Date?)

    init(_ plan: PlanState, subscription: SubscriptionRecord?, now: Date) {
        switch (plan, subscription) {
        case (.once, _):
            self = .once(
                subscriptionRenewsAt: subscription.flatMap { $0.renewal == .stops ? nil : max($0.endsAt, now) }
            )
        case let (.yearly(endsAt), nil):
            self = .yearly(endsAt: endsAt, renews: true)
        case let (.yearly, subscription?) where subscription.renewal == .retriesPayment:
            self = .paymentFailed(openUntil: subscription.endsAt)
        case let (.yearly, subscription?):
            let renews = subscription.renewal == .renews
            self = subscription.isFreeTrial
                ? .trial(endsAt: subscription.endsAt, renews: renews)
                : .yearly(endsAt: subscription.endsAt, renews: renews)
        case let (.none, subscription?) where subscription.renewal == .retriesPayment:
            self = .paymentFailed(openUntil: nil)
        case let (.none, subscription?) where subscription.endsAt <= now:
            self = .ended(subscription.endsAt)
        case (.none, _):
            self = .none
        }
    }

    var isRenewingSubscription: Bool {
        switch self {
        case let .trial(_, renews), let .yearly(_, renews):
            renews
        case .unanswered, .none, .ended, .paymentFailed, .once:
            false
        }
    }

    var hasSubscriptionToCancel: Bool {
        switch self {
        case .trial, .yearly:
            isRenewingSubscription
        case .paymentFailed, .once(_?):
            true
        case .unanswered, .none, .ended, .once(nil):
            false
        }
    }
}

struct FreeTrial: Equatable, Sendable {
    let days: Int
    let firstPayment: Date

    init?(period: DateComponents, startingAt now: Date, calendar: Calendar) {
        guard let firstPayment = calendar.date(byAdding: period, to: now),
              let days = calendar.dateComponents([.day], from: now, to: firstPayment).day,
              days > 0
        else {
            return nil
        }
        self.days = days
        self.firstPayment = firstPayment
    }
}
