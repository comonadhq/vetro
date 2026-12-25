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

    // [control:mac-panel-form]
    func testThisMacHasOneRowHeightAndACloseButtonInTheCorner() {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "workspace-mac-panel"]
        app.launch()
        let zoom = app.buttons["workspace.zoomButton"]
        XCTAssertTrue(zoom.waitForExistence(timeout: 10))
        let row = app.buttons.allElementsBoundByIndex.map(\.frame).filter { abs($0.midY - zoom.frame.midY) < 8 }
        XCTAssertGreaterThan(row.count, 2)
        for tile in row {
            XCTAssertEqual(tile.minY, zoom.frame.minY, accuracy: 0.1)
            XCTAssertEqual(tile.height, zoom.frame.height, accuracy: 0.1)
        }

        app.terminate()
        app.launchArguments += [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
        let name = app.staticTexts["Studio Mac"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons["Close"].firstMatch.frame.minY, name.frame.minY, accuracy: 1)
    }

    private func tapCenter(of element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
}
