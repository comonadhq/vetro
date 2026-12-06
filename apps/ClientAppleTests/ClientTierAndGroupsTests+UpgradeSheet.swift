import Foundation
import StoreKit
import Testing
import TransportCore
@testable import VetroClient

extension ClientTierAndGroupsTests {
    @Test("An extra-Host denial names the Free limit, and a Cloudflare denial names your own Tunnel and Personal")
    func eachRouteDenialOpensThePromptForItsLimit() {
        let extraHost = UpgradePromptReason(.extraHost).headline
        let cloudflare = UpgradePromptReason(.cloudflareTunnel).headline

        #expect(extraHost.hasPrefix("Free includes 1 Mac on the local network or Tailscale."))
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
        let session = try makeCleanStoreKitSession()
        defer { session.resetToDefaultState() }
        let store = makeLiveStoreKitPolicyStore()

        await store.loadStoreProducts()
        let rows = PersonalUpgradePlanRow.rows(for: store.availableProducts)

        #expect(rows.map(\.productID) == [.personalYearly, .personalLifetime])
        #expect(rows.map(\.price) == ["$15.99", "$39.99"])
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
        #expect(PersonalUpgradeCopy.appStoreCountryLine(countryCode: countryCode) == line)
    }

    @Test("A GBR test storefront reaches the upgrade sheet as the United Kingdom line")
    func sessionStorefrontReachesTheCountryLine() async throws {
        let session = try makeCleanStoreKitSession()
        defer { session.resetToDefaultState() }
        session.storefront = "GBR"
        let store = makeLiveStoreKitPolicyStore()

        await store.loadStoreProducts()

        #expect(
            PersonalUpgradeCopy.appStoreCountryLine(countryCode: store.storefrontCountryCode)
                == "App Store country or region: United Kingdom"
        )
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
