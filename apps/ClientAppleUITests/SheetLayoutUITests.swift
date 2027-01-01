import XCTest

@MainActor
final class SheetLayoutUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testTypedPairingValuesStayAndAnErrorShowsOnScreen() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("pair-mac-manual", textSize: .large)
        let values = app.buttons["pairing.values"]
        let address = app.textFields["Address"]
        XCTAssertTrue(values.scrollsIntoReach(in: app))
        XCTAssertFalse(address.exists)
        values.tap()
        for name in ["Address", "Name", "Mac Key", "One-Time Key"] {
            XCTAssertTrue(app.textFields[name].appears(), "no field is named \(name)")
        }
        let submit = app.buttons["Pair Manually"]
        XCTAssertTrue(submit.scrollsIntoReach(in: app))
        submit.tap()
        let error = app.staticTexts["The address is empty. Copy it from Vetro on the Mac."]
        XCTAssertTrue(error.takesTaps(), "the error shows outside the visible part of the form")

        address.tap()
        address.typeText("lan://192.168.1.20:47800")
        XCTAssertFalse(app.textFields["Port"].exists, "a whole address needs no port")
        app.tap("Back")
        app.tap("Enter Details Instead")
        XCTAssertTrue(address.hasValue("lan://192.168.1.20:47800"))
    }
}
