import XCTest

@MainActor
final class FirstRunUITests: XCTestCase {
    private static let screens = [
        "lobby-empty", "lobby-sent", "lobby-found", "lobby-network-off", "pair-mac-camera-off", "pair-mac-no-camera",
        "pair-mac-digits", "pair-mac-manual", "upgrade-after-pairing", "workspace-connecting-slow",
        "lobby-same-wifi", "lobby-away", "lobby-back", "away-access", "away-access-here", "tailnet-sign-in",
        "tailnet-signed-in", "lobby-asleep-no-wake", "lobby-trying", "lobby-pair-again", "lobby-tailscale-off"
    ]

    override func setUp() async throws {
        continueAfterFailure = true
    }

    // [control:first-run-voiceover]
    func testFirstRunPagesVoiceOverAudit() throws {
        for screen in Self.screens {
            try performStrictAudit(on: launch(screen), screen: screen)
        }
    }

    // [control:first-run-large-text]
    func testTheOneButtonStaysInReachAtTheLargestTextSize() {
        for (screen, button) in [
            ("lobby-empty", "lobby.scanButton"), ("lobby-network-off", "settings.open"),
            ("upgrade-after-pairing", "upgrade.buy")
        ] {
            let app = launch(screen, textSize: "UICTContentSizeCategoryAccessibilityXXXL")
            let target = app.buttons[button]
            XCTAssertTrue(target.waitForExistence(timeout: 10), screen)
            for _ in 0 ..< 8 where !target.isHittable {
                app.swipeUp()
            }
            XCTAssertTrue(target.isHittable, "\(button) on \(screen)")
        }
    }

    // [control:first-run-network-after-tap]
    func testTheLocalNetworkQuestionWaitsForTheFirstTap() {
        let app = launch("lobby-empty")
        let question = app.staticTexts["localNetwork.question"]
        XCTAssertFalse(question.waitForExistence(timeout: 2))
        app.buttons["lobby.scanButton"].tap()
        XCTAssertTrue(question.waitForExistence(timeout: 10))
    }

    func testSendToMacOpensTheShareSheet() {
        let app = launch("lobby-empty")
        app.buttons["lobby.sendToMac"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10))
    }

    func testTheStepsJoinTheFoundMac() {
        let app = launch("lobby-found")
        app.buttons["Set Up Another Mac"].tap()
        XCTAssertTrue(app.buttons["lobby.sendToMac"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["lobby.foundMac"].exists)
    }

    private func launch(_ screen: String, textSize: String = "UICTContentSizeCategoryL") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--vetro-ui-test-screen", screen, "-UIPreferredContentSizeCategoryName", textSize
        ]
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
