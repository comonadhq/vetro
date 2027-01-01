import Foundation
import StoreKit

protocol StoreKitBillingClient: Sendable {
    func loadProducts(ids: [String]) async throws -> [StoreKitProductInfo]
    func storefrontCountryCode() async -> String?
    func currentVerifiedEntitlements() async -> [VerifiedEntitlement]
    func latestSubscription() async -> SubscriptionRecord?
    func subscriptionChanges() -> AsyncStream<Void>
    func purchase(productID: String) async throws -> StoreKitPurchaseResult
    func syncAppStore() async throws
    func openSubscriptionManagement() async throws
    func observeTransactionUpdates(
        onReady: @escaping @Sendable () -> Void,
        onVerifiedChange: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never>
}

struct StoreKitProductInfo: Equatable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let displayPrice: String
    var monthlyPrice: String?
    var freeTrial: DateComponents?
}

enum StoreFailure: Error, Equatable, Sendable {
    case offline
    case noAnswer
    case purchasesOff
    case notForSale
    case unverified

    init(_ error: any Error) {
        switch error {
        case let failure as StoreFailure:
            self = failure
        case let StoreKitError.networkError(urlError):
            self = Self(urlError: urlError)
        case let urlError as URLError:
            self = Self(urlError: urlError)
        case Product.PurchaseError.purchaseNotAllowed:
            self = .purchasesOff
        case Product.PurchaseError.productUnavailable, StoreKitError.notAvailableInStorefront:
            self = .notForSale
        default:
            self = .noAnswer
        }
    }

    private init(urlError: URLError) {
        switch urlError.code {
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
            self = .offline
        default:
            self = .noAnswer
        }
    }

    var message: LocalizedStringResource {
        switch self {
        case .offline:
            "No internet connection. Connect this device, then try again."
        case .noAnswer:
            "The App Store did not answer. Wait a moment, then try again."
        case .purchasesOff:
            "Purchases are off on this device. Allow them in Settings, under Screen Time, then try again."
        case .notForSale:
            "The App Store does not sell Vetro in your country or region now. Try again later."
        case .unverified:
            "The App Store could not confirm this purchase. Tap Restore Purchases."
        }
    }
}

enum StoreProductLoad: Equatable, Sendable {
    case loaded([StoreKitProductInfo], storefrontCountryCode: String?)
    case failed(StoreFailure)
}

enum StoreKitPurchaseResult: Equatable, Sendable {
    case verified(VerifiedEntitlement)
    case pending
    case userCancelled
}

enum PurchaseOutcome: Equatable, Sendable {
    case unlocked
    case pending
    case userCancelled
    case failed(StoreFailure)
}

enum RestoreOutcome: Equatable, Sendable {
    case restored
    case nothingFound
    case nothingElse
    case userCancelled
    case failed(StoreFailure)
}

struct VerifiedEntitlement: Equatable, Sendable {
    let productID: String
    let expirationDate: Date?
}
