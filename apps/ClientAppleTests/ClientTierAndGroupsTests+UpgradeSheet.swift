import Foundation
import StoreKit
import Testing
import TransportCore
@testable import VetroClient

extension ClientTierAndGroupsTests {
    @Test("An extra-Host denial names the Free limit, and a Cloudflare denial names your own Tunnel and Personal")
    func eachRouteDenialOpensThePromptForItsLimit() {
        let extraHost = String(localized: UpgradePromptReason(.extraHost, includedHostName: nil).headline)
        let studioExtraHost = UpgradePromptReason(.extraHost, includedHostName: "Studio Mac").headline
        let cloudflare = String(localized: UpgradePromptReason(.cloudflareTunnel, includedHostName: nil).headline)

        #expect(extraHost.hasPrefix("Free includes 1 Mac on the local network or Tailscale."))
        #expect(String(localized: studioExtraHost).contains("Your included Mac is Studio Mac."))
        #expect(cloudflare.hasPrefix("Your own Cloudflare Tunnel needs Vetro Personal."))
    }

    @Test("The upgrade sheet copy shows no old price and no Tunnels plan, and names Tailscale only as a Free inclusion")
    func upgradeSheetCopyShowsOnlyTheCurrentOffer() {
        let oldOffers = ["24.99", "49.99", "7.99", "14.99", "tunnels", "cloud pro"]
        for copy in PersonalUpgradeCopy.appStoreVisibleStrings {
            #expect(oldOffers.allSatisfy { !copy.lowercased().contains($0) }, "\(copy)")
            let tailscaleSentences = copy.split(separator: ". ").filter { $0.contains("Tailscale") }
            #expect(tailscaleSentences.allSatisfy { $0.hasPrefix("Free ") }, "\(copy)")
        }
    }

    @Test(
        "The sheet rows show $15.99 a year and $39.99 once from the 2 loaded products [control:upgrade-sheet-prices]"
    )
    func upgradeSheetRowsShowEachLoadedProductPrice() async throws {
        try await withCleanStoreKitSession { _ in
            let store = makeLiveStoreKitPolicyStore()

            await store.loadStoreProducts()
            guard case let .loaded(products, _) = store.productLoad else {
                Issue.record("Expected loaded products, got \(String(describing: store.productLoad))")
                return
            }
            let rows = PersonalUpgradePlanRow.rows(for: products)

            #expect(rows.map(\.productID) == [.personalYearly, .personalLifetime])
            #expect(rows.map(\.price) == ["$15.99", "$39.99"])
        }
    }

    @Test(
        "A storefront code gives its country line, and no known storefront gives none [control:storefront-line]",
        arguments: [
            ("GBR", "App Store country or region: United Kingdom"),
            ("ZZZ", nil),
            (nil, nil)
        ] as [(String?, String?)]
    )
    func countryLineNamesTheStorefrontCountry(countryCode: String?, line: String?) {
        let actual = PersonalUpgradeCopy.appStoreCountryLine(countryCode: countryCode).map { String(localized: $0) }
        #expect(actual == line)
    }

    @Test("A GBR test storefront reaches the upgrade sheet as the United Kingdom line")
    func sessionStorefrontReachesTheCountryLine() async throws {
        try await withCleanStoreKitSession { session in
            try await setStorefront("GBR", on: session)
            let store = makeLiveStoreKitPolicyStore()

            await store.loadStoreProducts()
            guard case let .loaded(_, countryCode) = store.productLoad else {
                Issue.record("Expected loaded products, got \(String(describing: store.productLoad))")
                return
            }

            let actual = PersonalUpgradeCopy.appStoreCountryLine(countryCode: countryCode)
                .map { String(localized: $0) }
            #expect(actual == "App Store country or region: United Kingdom")
        }
        #expect(await Storefront.current?.countryCode == "USA")
    }

    @Test(
        "A failed load shows no buy row or country line, and a partial load only its rows [control:price-load-failure]"
    )
    func unloadedProductsShowNoBuyRowAndNoCountryLine() async {
        let keychain = InMemoryClientKeychainBackend()
        let store = makePolicyStore(
            keychain: keychain,
            hostStore: PairedHostStore(backend: keychain),
            adapter: StoreKitEntitlementAdapter(entitlementMode: .storeKitManaged, billingClient: OfflineGermanStore())
        )
        let yearly = StoreKitProductInfo(
            id: StoreKitProductID.personalYearly.rawValue,
            displayName: "Vetro Personal Yearly",
            displayPrice: "15,99 €"
        )

        await store.loadStoreProducts()

        #expect(store.productLoad == .failed(.storeError(URLError(.notConnectedToInternet).localizedDescription)))
        #expect(PersonalUpgradePlanRow.rows(for: [yearly]).map(\.price) == ["15,99 €"])
    }

    private func makeLiveStoreKitPolicyStore() -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return makePolicyStore(
            keychain: keychain,
            hostStore: PairedHostStore(backend: keychain),
            adapter: StoreKitEntitlementAdapter(
                entitlementMode: .storeKitManaged,
                billingClient: LiveStoreKitBillingClient()
            )
        )
    }
}

private struct OfflineGermanStore: StoreKitBillingClient {
    func loadProducts(ids _: [String]) async throws -> [StoreKitProductInfo] {
        throw URLError(.notConnectedToInternet)
    }

    func storefrontCountryCode() async -> String? {
        "DEU"
    }

    func currentVerifiedEntitlements() async -> [VerifiedEntitlement] {
        []
    }

    func purchase(productID _: String) async throws -> StoreKitPurchaseResult {
        .userCancelled
    }

    func syncAppStore() async throws {}

    func observeTransactionUpdates(
        onReady: @escaping @Sendable () -> Void,
        onVerifiedChange _: @escaping @Sendable () async -> Void
    ) -> Task<Void, Never> {
        onReady()
        return Task {}
    }
}
