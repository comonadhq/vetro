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
        let error = app.staticTexts["Host address is required."]
        XCTAssertTrue(error.waitForExistence(timeout: 10))
        XCTAssertTrue(error.isHittable, "the error shows outside the visible part of the form")
    }

    func testEachManualPairingFieldIsNamedByTheTitleBesideIt() {
        let app = launch("pair-mac-manual", textSize: "UICTContentSizeCategoryL")
        for title in ["Link", "Address", "Port", "Name", "Host Key", "Pre-Shared Key"] {
            XCTAssertTrue(app.textFields[title].waitForExistence(timeout: 10), "no field is named \(title)")
        }
    }

    func testAFieldRowKeepsHalfTheScreenWidthForItsFieldAtTheLargestTextSize() {
        let app = launch("pair-mac-manual", textSize: Self.largestTextSize)
        let field = app.textFields["Pre-Shared Key"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the field has no width, so it is not on screen")
        XCTAssertGreaterThan(field.frame.width, app.frame.width / 2)
    }

    func testTheSheetTitleStaysClearOfItsBarButtonsAtTheLargestTextSize() {
        let app = launch("pair-mac-manual", textSize: Self.largestTextSize)
        let title = app.staticTexts["Enter Details"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        for name in ["Back", "Close"] {
            let button = app.buttons[name]
            XCTAssertTrue(button.exists, "no \(name) button")
            XCTAssertFalse(title.frame.intersects(button.frame), "\(name) at \(button.frame) covers \(title.frame)")
        }
    }

    func testMacPanelOpensConnectionCheckAndReadOnlyOpensUpgrade() {
        let arguments = ["--vetro-ui-test-read-only"]
        let panel = launch("workspace-mac-panel", textSize: "UICTContentSizeCategoryL", extraArguments: arguments)
        let help = panel.buttons["workspace.macPanel.help"]
        XCTAssertTrue(help.waitForExistence(timeout: 10))
        help.tap()
        panel.buttons["Connection Check"].tap()
        XCTAssertTrue(panel.staticTexts["Connection Check"].waitForExistence(timeout: 10))

        let readOnly = launch("workspace-mac-panel", textSize: "UICTContentSizeCategoryL", extraArguments: arguments)
        let readOnlyButton = readOnly.buttons["workspace.readOnlyBadgeButton"]
        XCTAssertTrue(readOnlyButton.waitForExistence(timeout: 10))
        readOnlyButton.tap()
        XCTAssertTrue(readOnly.staticTexts["Vetro Personal"].waitForExistence(timeout: 10))
    }

    private func launch(
        _ screen: String,
        textSize: String,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [Self.screenArgument, screen, Self.textSizeArgument, textSize] + extraArguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
