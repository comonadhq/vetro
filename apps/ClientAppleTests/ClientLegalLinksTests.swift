import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import VetroClient

@MainActor
@Suite("Client Legal Links")
struct ClientLegalLinksTests {
    private static let expectedTermsURL = "https://vetro.comonad.co.uk/terms"
    private static let expectedPrivacyURL = "https://vetro.comonad.co.uk/privacy"

    @Test(
        "Upgrade sheet renders Terms and Privacy links with and without prices [control:client-upgrade-legal-links]"
    )
    func upgradeSheetRendersTermsAndPrivacyLinksWithAndWithoutPrices() async throws {
        let loadedStore = makeStore(billingClient: StubLegalBillingClient.loaded)
        let lines = try await recognizeRenderedLines(
            in: PersonalUpgradeSheetView(store: loadedStore),
            size: CGSize(width: 390, height: 2200),
            style: .light,
            waitUntil: { loadedStore.productLoad != nil }
        )

        for text in [
            "Vetro Yearly", "Vetro One-Time", "Terms of Use", "Privacy Policy", "App Store country or region",
            "Restore Purchases", "renews automatically", "See how to cancel", "Request a refund from Apple"
        ] {
            #expect(firstLine(containing: text, in: lines) != nil, "\(text) in \(lines)")
        }

        let failedStore = makeStore(billingClient: StubLegalBillingClient.offline)
        let failedLines = try await recognizeRenderedLines(
            in: PersonalUpgradeSheetView(store: failedStore),
            style: .light,
            waitUntil: { failedStore.productLoad != nil }
        )

        for text in ["No internet connection", "Try Again", "Terms of Use", "Privacy Policy", "Restore Purchases"] {
            #expect(firstLine(containing: text, in: failedLines) != nil, "\(text) in \(failedLines)")
        }
    }

    @Test(
        "Plan settings render Privacy Policy and Terms links [control:client-settings-privacy-link]"
    )
    func planSettingsRenderLegalLinks() async throws {
        let store = makeStore(entitlementMode: .storeKitManaged)
        let planLines = try await recognizeRenderedLines(
            in: PlanSettingsView(store: store, onOpenPlanPage: {}),
            style: .dark
        )
        #expect(firstLine(containing: "Legal", in: planLines) != nil)
        #expect(firstLine(containing: "Terms of Use", in: planLines) != nil)
        #expect(firstLine(containing: "Privacy Policy", in: planLines) != nil)

        for word in ["Privacy Policy", "Legal", "Terms of Use"] {
            let results = FunctionResults(query: word, macs: [], facts: FunctionFacts()).all
            #expect(results.map(\.function.place) == [.settings(.plan)])
        }
    }

    @Test("Legal links stay unconditional in Release builds and obey resolver laws [control:client-legal-links-laws]")
    func legalLinksResolverObeysOrderIdentityAndURLContract() throws {
        #expect(ClientLegalLinks.links(for: []).isEmpty)
        let allResolved = ClientLegalLinks.links(for: ClientLegalLinkKind.allCases)
        #expect(allResolved.count == ClientLegalLinkKind.allCases.count)
        #expect(allResolved.allSatisfy { $0.url.scheme == "https" })

        #expect(ClientLegalLinks.settingsHelpLinks.map(\.url.absoluteString) == ["https://vetro.comonad.co.uk/support"])

        let single = ClientLegalLinks.links(for: [.privacyPolicy])
        #expect(single.map(\.kind) == [.privacyPolicy])
        #expect(single.map(\.url.absoluteString) == [Self.expectedPrivacyURL])

        let pair = ClientLegalLinks.links(for: [.termsOfUse, .privacyPolicy])
        #expect(pair == ClientLegalLinks.upgradeSheetLinks)
        #expect(pair == ClientLegalLinks.planSettingsLinks)
        #expect(ClientLegalLinks.securitySettingsLinks == single)
        #expect(pair.map(\.url.absoluteString) == [Self.expectedTermsURL, Self.expectedPrivacyURL])

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for relativePath in [
            "apps/ClientApple/UI/ClientLegalLinks.swift",
            "apps/ClientApple/UI/PersonalUpgradeSheetView.swift",
            "apps/ClientApple/UI/Settings/PrivacySettingsView.swift",
            "apps/ClientApple/UI/Settings/PlanSettingsView.swift"
        ] {
            let source = try String(contentsOf: repoRoot.appendingPathComponent(relativePath), encoding: .utf8)
            #expect(!source.contains("#if DEBUG"), "DEBUG guard must not wrap legal links in \(relativePath)")
            #expect(!source.contains("#if !RELEASE"), "Release guard must not wrap legal links in \(relativePath)")
        }
    }

    private func makeStore(
        entitlementMode: EntitlementMode = .storeKitManaged,
        billingClient: any StoreKitBillingClient = StubLegalBillingClient.loaded
    ) -> WorkspaceStore {
        let keychain = InMemoryClientKeychainBackend()
        return WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(
                entitlementMode: entitlementMode,
                billingClient: billingClient
            ),
            enableBonjour: false,
            networkPathMonitor: nil
        )
    }

    private func firstLine(containing substring: String, in lines: [RecognizedLine]) -> RecognizedLine? {
        lines.first { $0.text.localizedStandardContains(substring) }
    }
}

private struct StubLegalBillingClient: StoreKitBillingClient {
    static let loaded = Self(shouldFail: false)
    static let offline = Self(shouldFail: true)

    let shouldFail: Bool

    func loadProducts(ids _: [String]) async throws -> [StoreKitProductInfo] {
        if shouldFail {
            throw URLError(.notConnectedToInternet)
        }
        return [
            StoreKitProductInfo(
                id: StoreKitProductID.personalYearly.rawValue,
                displayName: "Vetro Yearly",
                displayPrice: "$24.99"
            ),
            StoreKitProductInfo(
                id: StoreKitProductID.personalLifetime.rawValue,
                displayName: "Vetro One-Time",
                displayPrice: "$49.99"
            )
        ]
    }

    func storefrontCountryCode() async -> String? {
        "USA"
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
