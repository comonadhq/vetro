import XCTest

// [control:client-legal-links-ui]
@MainActor
final class LegalLinksUITests: XCTestCase {
    private static let screenArgument = "--vetro-ui-test-screen"
    private static let appearanceArgument = "--vetro-ui-test-appearance"
    private static let captureURLsArgument = "--vetro-ui-test-capture-urls"
    private static let expectedTermsURL = "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
    private static let expectedPrivacyURL = "https://vetro.comonad.co.uk/privacy"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testUpgradeSheetOpensTermsOfUseAndPrivacyPolicy() {
        let app = launch("upgrade", appearance: "light", captureURLs: true)
        let plansSection = app.otherElements["upgrade.plansSection"]
        XCTAssertTrue(plansSection.waitForExistence(timeout: 10), "Plans section container missing")

        let terms = plansSection.links["legal.termsOfUse"]
        let privacy = plansSection.links["legal.privacyPolicy"]
        let countryFooter = plansSection.staticTexts["App Store country or region: United States"]
        let restore = app.buttons["Restore Purchases"]

        XCTAssertTrue(terms.waitForExistence(timeout: 10), "Terms of Use link missing from Plans")
        XCTAssertTrue(privacy.waitForExistence(timeout: 10), "Privacy Policy link missing from Plans")
        XCTAssertTrue(countryFooter.waitForExistence(timeout: 10), "Country footer missing from Plans")
        XCTAssertTrue(restore.waitForExistence(timeout: 10), "Restore Purchases button missing")

        XCTAssertEqual(terms.label, "Terms of Use")
        XCTAssertEqual(privacy.label, "Privacy Policy")
        XCTAssertTrue(terms.isHittable)
        XCTAssertTrue(privacy.isHittable)
        XCTAssertLessThan(terms.frame.minY, privacy.frame.minY)
        XCTAssertLessThan(privacy.frame.minY, countryFooter.frame.minY)
        XCTAssertLessThan(countryFooter.frame.minY, restore.frame.minY)

        terms.tap()
        assertLastOpenedURL(Self.expectedTermsURL, in: app)

        privacy.tap()
        assertLastOpenedURL(Self.expectedPrivacyURL, in: app)
    }

    func testARestoreWithNoPurchaseShowsItsResultInTheBar() {
        let app = launch("upgrade", appearance: "light", captureURLs: false)
        let restore = app.buttons["Restore Purchases"]
        let buy = app.buttons["upgrade.buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 10), "Buy button missing")
        XCTAssertTrue(restore.waitForExistence(timeout: 10), "Restore Purchases button missing")
        let charge = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'First payment'")).firstMatch
        XCTAssertTrue(charge.waitForExistence(timeout: 10), "Charge sentence missing")
        for _ in 0 ..< 5 where restore.frame.maxY > charge.frame.minY {
            app.swipeUp()
        }

        restore.tap()

        let result = app.staticTexts[
            "No purchase found. Check that this device uses the Apple Account that paid, then try again."
        ]
        XCTAssertTrue(result.waitForExistence(timeout: 10), "Restore result missing")
        XCTAssertLessThanOrEqual(result.frame.maxY, charge.frame.minY)
    }

    func testSecurityAndPlanSettingsOpenLegalLinks() {
        let securityApp = launch("settings-security", appearance: "light", captureURLs: true)
        let securityPrivacy = securityApp.links["legal.privacyPolicy"]
        XCTAssertTrue(securityPrivacy.waitForExistence(timeout: 10))
        XCTAssertEqual(securityPrivacy.label, "Privacy Policy")
        XCTAssertTrue(securityPrivacy.isHittable)
        securityPrivacy.tap()
        assertLastOpenedURL(Self.expectedPrivacyURL, in: securityApp)

        let planApp = launch("settings-plan", appearance: "dark", captureURLs: true)
        let planTerms = planApp.links["legal.termsOfUse"]
        let planPrivacy = planApp.links["legal.privacyPolicy"]
        XCTAssertTrue(planTerms.waitForExistence(timeout: 10))
        XCTAssertTrue(planPrivacy.waitForExistence(timeout: 10))
        XCTAssertEqual(planTerms.label, "Terms of Use")
        XCTAssertEqual(planPrivacy.label, "Privacy Policy")
        planTerms.tap()
        assertLastOpenedURL(Self.expectedTermsURL, in: planApp)
        planPrivacy.tap()
        assertLastOpenedURL(Self.expectedPrivacyURL, in: planApp)
    }

    private func assertLastOpenedURL(_ expected: String, in app: XCUIApplication) {
        let indicator = app.otherElements["vetro.uiTest.lastOpenedURL"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 10), "URL capture indicator missing")
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", expected),
            object: indicator
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [expectation], timeout: 10),
            .completed,
            "Expected opened URL \(expected), got \(String(describing: indicator.value))"
        )
    }

    private func launch(
        _ screen: String,
        appearance: String,
        captureURLs: Bool
    ) -> XCUIApplication {
        let app = XCUIApplication()
        var args = [Self.screenArgument, screen, Self.appearanceArgument, appearance]
        if captureURLs {
            args.append(Self.captureURLsArgument)
        }
        app.launchArguments = args
        app.launch()
        let marker = app.otherElements["vetro.screen.\(screen)"]
        XCTAssertTrue(marker.waitForExistence(timeout: 20), "\(screen) did not appear")
        return app
    }
}
