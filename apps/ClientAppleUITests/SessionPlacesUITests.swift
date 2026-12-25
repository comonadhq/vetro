import XCTest

// [control:session-message-hit]
@MainActor
final class SessionPlacesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testALongMessageLeavesTheToolsFree() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--vetro-ui-test-screen", "surface-notice",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
        let toolButton = app.buttons["workspace.toolButton"]
        XCTAssertTrue(toolButton.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Dismiss"].exists, "no message")
        XCTAssertEqual(toolButton.value as? String, "Pointer")

        tapCenter(of: toolButton)
        let touch = app.buttons["workspace.tool.touch"]
        XCTAssertTrue(touch.waitForExistence(timeout: 5), "the message took the tap for the V button")
        tapCenter(of: touch)
        XCTAssertTrue(touch.waitForNonExistence(timeout: 5), "the message took the tap for the tool")
        XCTAssertEqual(toolButton.value as? String, "Touch")
    }

    private func tapCenter(of element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
}
