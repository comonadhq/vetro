import XCTest

// [control:keyboard-gesture-pulls]
@MainActor
final class KeyboardGestureUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testVAndTheHandleMoveTheKeyboard() {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "workspace-split"]
        app.launch()
        let button = app.buttons["workspace.toolButton"]
        let handle = app.buttons["workspace.keyboardHandle"].firstMatch
        let space = app.buttons["Space"]
        XCTAssertTrue(handle.waitForExistence(timeout: 10), "no handle")
        XCTAssertEqual(handle.label, "Hide Keyboard")

        pull(handle, by: 200)
        XCTAssertTrue(space.waitForNonExistence(timeout: 5), "a pull on the handle did not hide the keys")
        XCTAssertFalse(handle.exists)

        pull(button, by: -30)
        XCTAssertFalse(space.exists, "a short pull showed the keys")
        XCTAssertFalse(app.buttons["workspace.tool.pointer"].exists, "a pull opened the tools")

        pull(button, by: -200)
        XCTAssertTrue(space.waitForExistence(timeout: 5), "a pull on V did not show the keys")

        handle.tap()
        XCTAssertTrue(space.waitForNonExistence(timeout: 5), "a tap on the handle did not hide the keys")

        button.tap()
        XCTAssertTrue(
            app.buttons["workspace.tool.pointer"].waitForExistence(timeout: 5),
            "a tap did not open the tools"
        )
    }

    private func pull(_ element: XCUIElement, by distance: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: 0, dy: distance))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 200, thenHoldForDuration: 0.2)
    }
}
