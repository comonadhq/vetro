import XCTest

@MainActor
final class SheetLayoutUITests: XCTestCase {
    private static let screenArgument = "--vetro-ui-test-screen"
    private static let textSizeArgument = "-UIPreferredContentSizeCategoryName"
    private static let largestTextSize = "UICTContentSizeCategoryAccessibilityXXXL"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testAPairingErrorShowsOnScreenWhenTheUserSubmitsAtTheBottomOfTheForm() {
        let app = launch("pair-mac-manual", textSize: "UICTContentSizeCategoryXXXL")
        openTheValues(in: app)
        let submit = app.buttons["Pair Manually"]
        XCTAssertTrue(submit.waitForExistence(timeout: 10))
        for _ in 0 ..< 6 where !submit.isHittable {
            app.swipeUp()
        }
        submit.tap()
        let error = app.staticTexts["The address is empty. Copy it from Vetro on the Mac."]
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertTrue(error.isHittable, "the error shows outside the visible part of the form")
    }

    func testManualPairingFormStaysReadableAtTheLargestTextSize() {
        let app = launch("pair-mac-manual", textSize: Self.largestTextSize)
        let title = app.staticTexts["Enter Details"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        for name in ["Back", "Close"] {
            let button = app.buttons[name]
            XCTAssertTrue(button.exists, "no \(name) button")
            XCTAssertFalse(title.frame.intersects(button.frame), "\(name) at \(button.frame) covers \(title.frame)")
        }
        openTheValues(in: app)
        XCTAssertFalse(app.textFields["Port"].exists, "a whole address needs no port")
        for name in ["Address", "Name", "Mac Key", "One-Time Key"] {
            XCTAssertTrue(app.textFields[name].waitForExistence(timeout: 10), "no field is named \(name)")
        }
        XCTAssertGreaterThan(app.textFields["One-Time Key"].frame.width, app.frame.width / 2)
    }

    func testTypedValuesStayAfterBack() {
        let app = launch("pair-mac-manual", textSize: "UICTContentSizeCategoryL")
        openTheValues(in: app)
        app.textFields["Address"].tap()
        app.textFields["Address"].typeText("lan://192.168.1.20:47800")
        app.buttons["Back"].tap()
        let again = app.buttons["Enter Details Instead"]
        XCTAssertTrue(again.waitForExistence(timeout: 10))
        again.tap()
        XCTAssertTrue(app.textFields["Address"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.textFields["Address"].value as? String, "lan://192.168.1.20:47800")
    }

    private func openTheValues(in app: XCUIApplication) {
        let values = app.buttons["pairing.values"]
        XCTAssertTrue(values.waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["Address"].exists)
        for _ in 0 ..< 6 where !values.isHittable {
            app.swipeUp()
        }
        values.tap()
        XCTAssertTrue(app.textFields["Address"].waitForExistence(timeout: 10))
    }

    private func launch(_ screen: String, textSize: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [Self.screenArgument, screen, Self.textSizeArgument, textSize]
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
