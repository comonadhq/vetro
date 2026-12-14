import CoreProtocol
import Foundation
import SwiftUI
import Testing
import UIKit
import Vision
@testable import VetroClient

@MainActor
@Suite("Client Legal Links")
struct ClientLegalLinksTests {
    private static let expectedTermsURL = "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
    private static let expectedPrivacyURL = "https://vetro.comonad.co.uk/privacy"

    @Test(
        "Upgrade sheet renders Terms and Privacy links in light and dark [control:client-upgrade-legal-links]"
    )
    func upgradeSheetRendersTermsAndPrivacyLinksInLightAndDark() async throws {
        for style in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let loadedStore = makeStore(billingClient: StubLegalBillingClient.loaded)
            let lines = try await recognizeRenderedLines(
                in: PersonalUpgradeSheetView(store: loadedStore, reason: .manual),
                style: style,
                waitUntil: { loadedStore.productLoad != nil }
            )
            #expect(auditRenderedLegalLabels([.termsOfUse, .privacyPolicy], in: lines).isEmpty)

            let plansLine = try #require(firstLine(containing: "Plans", in: lines))
            let yearlyLine = try #require(firstLine(containing: "Vetro Personal Yearly", in: lines))
            let lifetimeLine = try #require(firstLine(containing: "Vetro Personal Lifetime", in: lines))
            let termsLine = try #require(firstLine(containing: "Terms of Use", in: lines))
            let privacyLine = try #require(firstLine(containing: "Privacy Policy", in: lines))
            let countryLine = try #require(firstLine(containing: "App Store country or region", in: lines))
            let restoreLine = try #require(firstLine(containing: "Restore Purchases", in: lines))

            #expect(plansLine.midYFromTop < yearlyLine.midYFromTop)
            #expect(yearlyLine.midYFromTop < lifetimeLine.midYFromTop)
            #expect(lifetimeLine.midYFromTop < termsLine.midYFromTop)
            #expect(termsLine.midYFromTop < privacyLine.midYFromTop)
            #expect(privacyLine.midYFromTop < countryLine.midYFromTop)
            #expect(countryLine.midYFromTop < restoreLine.midYFromTop)
        }

        let failedStore = makeStore(billingClient: StubLegalBillingClient.offline)
        let failedLines = try await recognizeRenderedLines(
            in: PersonalUpgradeSheetView(store: failedStore, reason: .manual),
            style: .light,
            waitUntil: { failedStore.productLoad != nil }
        )
        #expect(auditRenderedLegalLabels([.termsOfUse, .privacyPolicy], in: failedLines).isEmpty)

        let failedPlansLine = try #require(firstLine(containing: "Plans", in: failedLines))
        let unavailableLine = try #require(firstLine(containing: "Prices are not available", in: failedLines))
        let retryLine = try #require(firstLine(containing: "Try Again", in: failedLines))
        let failedTermsLine = try #require(firstLine(containing: "Terms of Use", in: failedLines))
        let failedPrivacyLine = try #require(firstLine(containing: "Privacy Policy", in: failedLines))
        let failedRestoreLine = try #require(firstLine(containing: "Restore Purchases", in: failedLines))

        #expect(failedPlansLine.midYFromTop < unavailableLine.midYFromTop)
        #expect(unavailableLine.midYFromTop < retryLine.midYFromTop)
        #expect(retryLine.midYFromTop < failedTermsLine.midYFromTop)
        #expect(failedTermsLine.midYFromTop < failedPrivacyLine.midYFromTop)
        #expect(failedPrivacyLine.midYFromTop < failedRestoreLine.midYFromTop)
        #expect(
            failedTermsLine.midYFromTop - retryLine.midYFromTop
                < failedRestoreLine.midYFromTop - failedPrivacyLine.midYFromTop
        )
    }

    @Test(
        "Security and Plan settings render Privacy Policy and Terms links [control:client-settings-privacy-link]"
    )
    func securityAndPlanSettingsRenderLegalLinks() async throws {
        let store = makeStore(entitlementMode: .storeKitManaged)
        let securityLines = try await recognizeRenderedLines(in: SecuritySettingsView(store: store), style: .light)
        #expect(firstLine(containing: "Legal", in: securityLines) != nil)
        #expect(auditRenderedLegalLabels([.privacyPolicy], in: securityLines).isEmpty)

        let planLines = try await recognizeRenderedLines(
            in: PlanSettingsView(store: store, onOpenUpgrade: { _ in }),
            style: .dark
        )
        #expect(firstLine(containing: "Legal", in: planLines) != nil)
        #expect(auditRenderedLegalLabels([.termsOfUse, .privacyPolicy], in: planLines).isEmpty)

        let selfBuiltStore = makeStore(entitlementMode: .selfBuilt)
        let selfBuiltPlanLines = try await recognizeRenderedLines(
            in: PlanSettingsView(store: selfBuiltStore, onOpenUpgrade: { _ in }),
            style: .light
        )
        #expect(auditRenderedLegalLabels([.termsOfUse, .privacyPolicy], in: selfBuiltPlanLines).isEmpty)

        #expect(SettingsIndex.settingsSearch("Privacy Policy").map(\.destination) == [.security, .plan])
        #expect(SettingsIndex.settingsSearch("Legal").map(\.destination) == [.security, .plan])
        #expect(SettingsIndex.settingsSearch("Terms of Use").map(\.destination) == [.plan])
    }

    @Test("Missing a legal link fails the rendered link audit")
    func missingLegalLinkFailsRenderedAudit() async throws {
        let termsOnly = try #require(ClientLegalLinks.links(for: [.termsOfUse]).first)
        let termsOnlyLines = try await recognizeRenderedLines(
            in: KitCard { ClientLegalLinkRow(link: termsOnly) },
            style: .light
        )
        #expect(
            auditRenderedLegalLabels([.termsOfUse, .privacyPolicy], in: termsOnlyLines)
                == ["missing:Privacy Policy"]
        )

        let privacyOnly = try #require(ClientLegalLinks.links(for: [.privacyPolicy]).first)
        let privacyOnlyLines = try await recognizeRenderedLines(
            in: KitCard { ClientLegalLinkRow(link: privacyOnly) },
            style: .light
        )
        #expect(
            auditRenderedLegalLabels([.termsOfUse, .privacyPolicy], in: privacyOnlyLines)
                == ["missing:Terms of Use"]
        )
    }

    @Test("Legal links stay unconditional in Release builds and obey resolver laws [control:client-legal-links-laws]")
    func legalLinksResolverObeysOrderIdentityAndURLContract() throws {
        #expect(ClientLegalLinks.links(for: []).isEmpty)
        let allResolved = ClientLegalLinks.links(for: ClientLegalLinkKind.allCases)
        #expect(allResolved.count == ClientLegalLinkKind.allCases.count)
        #expect(allResolved.allSatisfy { $0.url.scheme == "https" })

        let single = ClientLegalLinks.links(for: [.privacyPolicy])
        #expect(single.map(\.kind) == [.privacyPolicy])
        #expect(single.map(\.url.absoluteString) == [Self.expectedPrivacyURL])

        let pair = ClientLegalLinks.links(for: [.termsOfUse, .privacyPolicy])
        #expect(pair == ClientLegalLinks.upgradeSheetLinks)
        #expect(pair == ClientLegalLinks.planSettingsLinks)
        #expect(ClientLegalLinks.securitySettingsLinks == single)
        #expect(pair.map(\.url.absoluteString) == [Self.expectedTermsURL, Self.expectedPrivacyURL])
        #expect(
            ClientLegalLinks.links(for: [.termsOfUse]) + ClientLegalLinks.links(for: [.privacyPolicy])
                == ClientLegalLinks.links(for: [.termsOfUse, .privacyPolicy])
        )
        #expect(
            ClientLegalLinks.links(for: []) + pair == pair
                && pair + ClientLegalLinks.links(for: []) == pair
        )

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for relativePath in [
            "apps/ClientApple/UI/ClientLegalLinks.swift",
            "apps/ClientApple/UI/PersonalUpgradeSheetView.swift",
            "apps/ClientApple/UI/Settings/SecuritySettingsView.swift",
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

    private func auditRenderedLegalLabels(
        _ required: [ClientLegalLinkKind],
        in lines: [RecognizedLine]
    ) -> [String] {
        var failures: [String] = []
        for kind in required {
            let expected = String(localized: kind.title)
            if firstLine(containing: expected, in: lines) == nil {
                failures.append("missing:\(expected)")
            }
        }
        return failures
    }

    private func firstLine(containing substring: String, in lines: [RecognizedLine]) -> RecognizedLine? {
        lines.first { $0.text.localizedStandardContains(substring) }
    }

    private func recognizeRenderedLines(
        in view: some View,
        style: UIUserInterfaceStyle,
        waitUntil ready: (@MainActor () -> Bool)? = nil
    ) async throws -> [RecognizedLine] {
        let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
        let image = try await TestWindowLease.withWindow(frame: bounds) { window in
            window.overrideUserInterfaceStyle = style
            let host = UIHostingController(rootView: view)
            host.overrideUserInterfaceStyle = style
            window.rootViewController = host
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            CATransaction.flush()

            if let ready {
                let clock = ContinuousClock()
                let deadline = clock.now.advanced(by: .seconds(2))
                while !ready(), clock.now < deadline {
                    try Task.checkCancellation()
                    await Task.yield()
                    try await Task.sleep(for: .milliseconds(10))
                }
                window.layoutIfNeeded()
                CATransaction.flush()
            }

            let format = UIGraphicsImageRendererFormat()
            format.scale = 2
            format.opaque = true
            return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
                _ = window.drawHierarchy(in: bounds, afterScreenUpdates: true)
            }
        }

        let cgImage = try #require(image.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: cgImage).perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else {
                return nil
            }
            return RecognizedLine(text: text, midYFromTop: 1 - observation.boundingBox.midY)
        }
    }
}

private struct RecognizedLine: Equatable {
    let text: String
    let midYFromTop: CGFloat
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
                displayName: "Vetro Personal Yearly",
                displayPrice: "$15.99"
            ),
            StoreKitProductInfo(
                id: StoreKitProductID.personalLifetime.rawValue,
                displayName: "Vetro Personal Lifetime",
                displayPrice: "$39.99"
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
