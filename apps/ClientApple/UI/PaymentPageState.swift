import Foundation

struct PaymentOffer: Equatable, Identifiable, Sendable {
    let productID: StoreKitProductID
    let name: String
    let price: String
    var monthlyPrice: String?
    let trial: FreeTrial?

    var id: StoreKitProductID {
        productID
    }
}

enum PaymentPageState: Equatable, Sendable {
    case loading
    case failed(StoreFailure)
    case offers([PaymentOffer])
    case fixPayment
    case cancelSubscription
    case nothingToPay

    init(load: StoreProductLoad?, details: PlanDetails, now: Date, calendar: Calendar) {
        switch (details, load) {
        case (.once(_?), _):
            self = .cancelSubscription
        case (.once(nil), _):
            self = .nothingToPay
        case (.paymentFailed, _):
            self = .fixPayment
        case (_, nil):
            self = .loading
        case let (_, .failed(failure)?):
            self = .failed(failure)
        case let (_, .loaded(products, _)?):
            let offers = Self.offeredIDs(for: details).compactMap { productID in
                products.first { $0.id == productID.rawValue }.map { product in
                    PaymentOffer(
                        productID: productID,
                        name: product.displayName,
                        price: product.displayPrice,
                        monthlyPrice: product.monthlyPrice,
                        trial: product.freeTrial.flatMap {
                            FreeTrial(period: $0, startingAt: now, calendar: calendar)
                        }
                    )
                }
            }
            self = offers.isEmpty ? .failed(.notForSale) : .offers(offers)
        }
    }

    var offers: [PaymentOffer] {
        if case let .offers(offers) = self { offers } else { [] }
    }

    var sellsPlan: Bool {
        switch self {
        case .loading, .failed, .offers:
            true
        case .fixPayment, .cancelSubscription, .nothingToPay:
            false
        }
    }

    private static func offeredIDs(for details: PlanDetails) -> [StoreKitProductID] {
        switch details {
        case .unanswered, .none, .ended:
            StoreKitProductID.allCases
        case .trial, .yearly:
            [.personalLifetime]
        case .paymentFailed, .once:
            []
        }
    }
}
