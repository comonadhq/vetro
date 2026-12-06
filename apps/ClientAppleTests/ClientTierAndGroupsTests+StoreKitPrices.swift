import Foundation
import StoreKit
import Testing
@testable import VetroClient

extension ClientTierAndGroupsTests {
    @Test(
        "StoreKit sells Personal at 15.99 a year and 39.99 once, and each fallback matches [control:storekit-prices]"
    )
    func storeKitSellsPersonalAtCurrentPrices() async throws {
        let session = try makeCleanStoreKitSession()
        defer { session.resetToDefaultState() }

        let products = try await Product.products(for: StoreKitProductID.allCases.map(\.rawValue))
        let yearly = try #require(products.first { $0.id == StoreKitProductID.personalYearly.rawValue })
        let lifetime = try #require(products.first { $0.id == StoreKitProductID.personalLifetime.rawValue })
        #expect(products.count == 2)
        #expect(yearly.price == Decimal(1599) / 100)
        #expect(lifetime.price == Decimal(3999) / 100)
        #expect(StoreKitProductID.personalYearly.fallbackPrice == "\(yearly.displayPrice) / year")
        #expect(StoreKitProductID.personalLifetime.fallbackPrice == "\(lifetime.displayPrice) once")
    }
}
