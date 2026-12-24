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
            "You need the Vetro plan", "free days first", "One payment", "First payment", "Start 3 Free Days"
        ].map { try height(of: $0, in: lines) }

        #expect(others.allSatisfy { $0 < min(yearly, once) }, "\(others) \(yearly) \(once)")
    }

    @Test("An iPhone on its side shows both prices, the first payment and the button at the same time")
    func iPhoneOnItsSideShowsBothPricesAndTheButton() async throws {
        let lines = try await render(size: CGSize(width: 874, height: 440)) {
            $0.environment(\.verticalSizeClass, .compact)
        }

        for text in ["$24.99 a year", "$49.99 once", "One payment", "First payment", "Start 3 Free Days"] {
            _ = try height(of: text, in: lines)
        }
    }

    @Test("At the largest text size, the prices and the button stand before the list of the plan")
    func pricesStandFirstAtTheLargestTextSize() async throws {
        let lines = try await render(size: CGSize(width: 402, height: 2400)) {
            $0.environment(\.dynamicTypeSize, .accessibility5)
        }

        let positions = try ["$24.99", "$49.99", "First payment", "Start 3", "All your"].map { text in
            try #require(lines.first { $0.text.localizedStandardContains(text) }, "\(text) \(lines.map(\.text))")
                .midYFromTop
        }

        #expect(positions == positions.sorted(), "\(positions)")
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
