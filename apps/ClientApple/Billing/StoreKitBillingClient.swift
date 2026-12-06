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

enum StoreProductLoad: Equatable, Sendable {
    case loaded([StoreKitProductInfo], storefrontCountryCode: String?)
    case failed(reason: String)
}

enum StoreKitPurchaseResult: Equatable, Sendable {
    case verified(productID: String)
    case pending
    case userCancelled
    case unverified(String)
}

struct VerifiedEntitlement: Equatable, Sendable {
    let productID: String
    let expirationDate: Date?
}
