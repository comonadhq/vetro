import XCTest

@MainActor
final class SessionMomentsUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testEachMomentHasItsNameAndPassesTheAudit() throws {
        for (screen, button) in [
            ("workspace-practice-bigger", "workspace.guideCard.close"), ("workspace-pencil-offer", "Draw"),
            ("clipboard-ready", "workspace.pasteOnTheMac"), ("workspace-command-sent", "Dismiss")
        ] {
            let app = launch(screen)
            XCTAssertTrue(app.buttons[button].waitForExistence(timeout: 10), "no \(button) on \(screen)")
            try performStrictAudit(on: app, screen: screen, types: .sufficientElementDescription)
            app.terminate()
        }
    }

    // [control:commands-empty-keyboard]
    func testCommandsWithNoCommandOpensTheKeyboardAtOnce() {
        let app = launch("workspace-commands-empty")
        let field = app.searchFields["commands.searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Type a word from any menu, such as Save or Export."].exists)
        field.typeText("sa")
        XCTAssertEqual(field.value as? String, "sa")
    }

    // [control:practice-again-tile]
    func testGesturesInThisMacStartsThePracticeAgain() {
        let app = launch("workspace-split")
        tap("workspace.toolButton", in: app)
        tap("workspace.tool.mac", in: app)
        tap("Gestures", in: app)
        tap("gestureGuide.practiceAgain", in: app)
        let card = app.descendants(matching: .any)["workspace.guideCard.text"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertEqual(card.value as? String, "1 of 5")
        XCTAssertFalse(app.buttons["gestureGuide.practiceAgain"].exists)
    }

    private func tap(_ name: String, in app: XCUIApplication) {
        let element = app.buttons[name]
        XCTAssertTrue(element.waitForExistence(timeout: 10), "no \(name) button")
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen]
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
