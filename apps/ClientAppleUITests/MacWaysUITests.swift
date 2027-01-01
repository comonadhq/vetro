import XCTest

@MainActor
final class MacWaysUITests: XCTestCase {
    private static let minTargetPoints = 43.99

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:mac-ways-voice]
    func testAWayOpensItsAddressesInPlace() throws {
        let app = launch("connection-check")
        waitForSentence("Opens from here with Wi-Fi", in: app)

        let tailscale = app.buttons["ways.tailscale"]
        XCTAssertTrue(tailscale.waitForExistence(timeout: 10))
        XCTAssertEqual(tailscale.value as? String, "Collapsed")
        XCTAssertFalse(app.buttons["Use This Way Now"].exists)
        tailscale.tap()

        let address = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "studio-vetro.tail1a2b3.ts.net")).firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        XCTAssertEqual(tailscale.value as? String, "Expanded")
        let use = app.buttons["Use This Way Now"]
        XCTAssertTrue(use.waitForExistence(timeout: 10))
        XCTAssertGreaterThanOrEqual(use.frame.height, Self.minTargetPoints)
        XCTAssertGreaterThanOrEqual(tailscale.frame.height, Self.minTargetPoints)
        try performStrictAudit(on: app, screen: "connection-check")
    }

    // [control:mac-ways-voice-states]
    func testTheWaysOfASleepingMacAndOfAMacFarAwayVoiceOverAudit() throws {
        let asleep = launch("mac-ways-asleep")
        waitForSentence("This Mac is asleep. Vetro checks it only when you ask.", in: asleep)
        XCTAssertTrue(asleep.buttons["Check Again"].isEnabled)
        try performStrictAudit(on: asleep, screen: "mac-ways-asleep")

        let away = launch("mac-ways-away")
        waitForSentence("Opens from here with Tailscale", in: away)
        XCTAssertTrue(away.buttons["ways.wifi"].label.contains("Away from its Wi-Fi"))
        try performStrictAudit(on: away, screen: "mac-ways-away")
    }

    private func waitForSentence(_ text: String, in app: XCUIApplication) {
        let sentence = app.staticTexts["ways.sentence"]
        XCTAssertTrue(sentence.waitForExistence(timeout: 10))
        XCTAssertTrue(sentence.wait(for: \.label, toEqual: text, timeout: 10), sentence.label)
    }

    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen]
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
