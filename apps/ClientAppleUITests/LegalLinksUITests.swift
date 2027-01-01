import XCTest

// [control:client-legal-links-ui]
@MainActor
final class LegalLinksUITests: XCTestCase {
    private static let terms = "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
    private static let privacy = "https://vetro.comonad.co.uk/privacy"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testThePaymentPageOpensItsLegalLinksAndRestoresAPurchase() throws {
        try requirePhone()
        let app = XCUIApplication.showing("upgrade", ["--vetro-ui-test-capture-urls"])
        let buy = app.buttons["upgrade.buy"]
        XCTAssertTrue(buy.takesTaps(), "Buy button missing")
        let plans = app.otherElements["upgrade.plansSection"]
        let terms = plans.links["legal.termsOfUse"]
        let privacy = plans.links["legal.privacyPolicy"]
        XCTAssertTrue(terms.takesTaps())
        XCTAssertEqual(terms.label, "Terms of Use")
        XCTAssertEqual(privacy.label, "Privacy Policy")
        XCTAssertTrue(plans.staticTexts["App Store country or region: United States"].exists)
        terms.tap()
        XCTAssertTrue(lastOpenedURL(in: app).hasValue(Self.terms))
        privacy.tap()
        XCTAssertTrue(lastOpenedURL(in: app).hasValue(Self.privacy))

        let restore = app.buttons["Restore Purchases"]
        let charge = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'First payment'")).firstMatch
        XCTAssertTrue(restore.appears())
        XCTAssertTrue(charge.appears(), "Charge sentence missing")
        for _ in 0 ..< 5 where restore.frame.maxY > charge.frame.minY {
            app.swipeUp()
        }
        restore.tap()
        let result = app.staticTexts[
            "No purchase found. Check that this device uses the Apple Account that paid, then try again."
        ]
        XCTAssertTrue(result.appears(), "Restore result missing")
        XCTAssertLessThanOrEqual(result.frame.maxY, charge.frame.minY)
    }

    func testThePrivacySettingsOpenThePolicyAndChangeTheLevel() throws {
        try requirePhone()
        let app = XCUIApplication.showing("settings-privacy", ["--vetro-ui-test-capture-urls"])
        let link = app.links["legal.privacyPolicy"]
        XCTAssertTrue(link.takesTaps())
        XCTAssertEqual(link.label, "Privacy Policy")
        link.tap()
        XCTAssertTrue(lastOpenedURL(in: app).hasValue(Self.privacy))

        let relaxed = app.buttons["settings.privacy.relaxed"]
        let strong = app.buttons["settings.privacy.private"]
        XCTAssertTrue(relaxed.isSelected)
        strong.tap()
        XCTAssertTrue(holds { strong.isSelected && !relaxed.isSelected }, "a tap did not change the level")
        app.tap("settings.privacy.customize")
        XCTAssertTrue(app.switches["function.appLock"].hasValue("1"), "Private has no App Lock")
    }

    private func lastOpenedURL(in app: XCUIApplication) -> XCUIElement {
        app.otherElements["vetro.uiTest.lastOpenedURL"]
    }
}
