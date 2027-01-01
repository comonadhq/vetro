import SwiftUI
import Testing
@testable import VetroClient

@MainActor
@Suite("Payment Page Layout")
struct PaymentPageLayoutTests {
    @Test("Both full prices are the largest texts of the page [control:payment-price-size]")
    func bothFullPricesAreTheLargestTexts() async throws {
        let lines = try await render(size: CGSize(width: 390, height: 844))

        let yearly = try height(of: "$24.99 a year", in: lines)
        let once = try height(of: "$49.99 once", in: lines)
        let others = try [
            "Your Mac, wherever", "free days first", "One payment", "First payment", "Start 3 Free Days"
        ].map { try height(of: $0, in: lines) }

        #expect(others.allSatisfy { $0 < min(yearly, once) }, "\(others) \(yearly) \(once)")
    }

    private func height(of text: String, in lines: [RecognizedLine]) throws -> CGFloat {
        try #require(lines.first { $0.text.localizedStandardContains(text) }, "\(text) \(lines.map(\.text))").height
    }

    private func render(
        size: CGSize,
        change: (PersonalUpgradeSheetView) -> some View = { $0 }
    ) async throws -> [RecognizedLine] {
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: CountingStoreKitClient()
            ),
            enableBonjour: false,
            networkPathMonitor: nil
        )
        return try await recognizeRenderedLines(
            in: change(PersonalUpgradeSheetView(store: store)),
            size: size,
            style: .light,
            waitUntil: { store.productLoad != nil }
        )
    }
}
