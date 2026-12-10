import Foundation

protocol StoreKitBillingClient: Sendable {
    func loadProducts(ids: [String]) async throws -> [StoreKitProductInfo]
    func storefrontCountryCode() async -> String?
    func currentVerifiedEntitlements() async -> [VerifiedEntitlement]
    func purchase(productID: String) async throws -> StoreKitPurchaseResult
    func syncAppStore() async throws
    func observeTransactionUpdates(
        onReady: @escaping @Sendable () -> Void,
        onVerifiedChange: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never>
}

struct StoreKitProductInfo: Equatable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let displayPrice: String
}

enum StoreProductLoadFailure: Equatable, Sendable {
    case noPlansForSale
    case storeError(String)
}

enum StoreProductLoad: Equatable, Sendable {
    case loaded([StoreKitProductInfo], storefrontCountryCode: String?)
    case failed(StoreProductLoadFailure)
}

enum StoreKitPurchaseFailure: Equatable, Sendable {
    case productUnavailable(productID: String)
    case appMustBeActive
    case unverified(String)
    case unknownOutcome
    case storeError(String)

    var localizedMessage: LocalizedStringResource {
        switch self {
        case let .productUnavailable(productID):
            "Product \(productID) is unavailable."
        case .appMustBeActive:
            "App must be active to complete purchases."
        case let .unverified(detail):
            "Purchase verification failed: \(detail)"
        case .unknownOutcome:
            "Unknown StoreKit purchase outcome."
        case let .storeError(detail):
            "Purchase failed: \(detail)"
        }
    }
}

enum StoreKitPurchaseResult: Equatable, Sendable {
    case verified(productID: String)
    case pending
    case userCancelled
    case unverified(StoreKitPurchaseFailure)
}

struct VerifiedEntitlement: Equatable, Sendable {
    let productID: String
    let expirationDate: Date?
}
