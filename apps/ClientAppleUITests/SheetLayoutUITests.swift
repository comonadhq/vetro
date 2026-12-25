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
        for name in ["Link", "Address", "Port", "Name", "Mac Key", "One-Time Key"] {
            XCTAssertTrue(app.textFields[name].waitForExistence(timeout: 10), "no field is named \(name)")
        }
        XCTAssertGreaterThan(app.textFields["One-Time Key"].frame.width, app.frame.width / 2)
    }

    private func launch(_ screen: String, textSize: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [Self.screenArgument, screen, Self.textSizeArgument, textSize]
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
