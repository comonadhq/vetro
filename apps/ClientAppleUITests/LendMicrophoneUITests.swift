import XCTest

@MainActor
final class LendMicrophoneUITests: XCTestCase {
    private static let buttons = [
        "lend-microphone": "Stop",
        "lend-microphone-words": "Stop",
        "lend-microphone-ask-off": "Cancel",
        "lend-microphone-hand": "Stop",
        "lend-microphone-locked": "Talk Again",
        "lend-microphone-refused": "Talk Again"
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testEachStateHasANamedButtonAndPassesTheAudit() throws {
        for (screen, name) in Self.buttons.sorted(by: { $0.key < $1.key }) {
            let app = launch(screen, textSize: "UICTContentSizeCategoryL")
            let button = app.buttons["microphone.button"]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            XCTAssertEqual(button.label, name, screen)
            let saysItInACard = app.buttons["Open Settings"].exists
            XCTAssertEqual(saysItInACard, screen == "lend-microphone-refused", screen)
            XCTAssertNotEqual(app.staticTexts["microphone.state"].exists, saysItInACard, screen)
            try performStrictAudit(on: app, screen: screen)
        }
    }

    func testTheButtonStaysInReachAtTheLargestTextSize() {
        let app = launch("lend-microphone-words", textSize: "UICTContentSizeCategoryAccessibilityXXXL")
        let button = app.buttons["microphone.button"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        XCTAssertTrue(button.isHittable)
        XCTAssertTrue(app.frame.contains(button.frame), "\(button.frame) is outside of \(app.frame)")
        let words = app.staticTexts["microphone.words"]
        XCTAssertTrue(words.waitForExistence(timeout: 5))
        let state = app.staticTexts["microphone.state"]
        XCTAssertLessThanOrEqual(state.frame.maxY, words.frame.minY)
        XCTAssertLessThanOrEqual(words.frame.maxY, button.frame.minY, "the button covers the words")
    }

    private func launch(_ screen: String, textSize: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen, "-UIPreferredContentSizeCategoryName", textSize]
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
