import XCTest

@MainActor
final class FunctionHomesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:mac-panel-opens-homes]
    func testThisMacOpensSettingsAndMacDetailsInASession() {
        let app = launch("workspace-mac-panel")
        tap("Settings", in: app)
        XCTAssertTrue(app.staticTexts["Tailscale"].waitForExistence(timeout: 10))
        tap("Close", in: app)

        openThisMac(in: app)
        tap("Mac Details", in: app)
        XCTAssertTrue(app.staticTexts["Routes"].waitForExistence(timeout: 10))
        button("Connection Check", in: app).tap()
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Mac Kind"].exists)
        tap("Back", in: app)
        XCTAssertTrue(app.staticTexts["Mac Kind"].waitForExistence(timeout: 10))
        tap("Close", in: app)
        XCTAssertTrue(app.otherElements["workspace.videoSurface"].waitForExistence(timeout: 10))
    }

    // [control:device-groups-page]
    func testDeviceGroupsPageAddsAndDeletesAGroup() {
        let app = launch("settings-device-groups")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Studio")
        tap("Add Group", in: app)
        let row = app.staticTexts["Studio"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.swipeLeft()
        tap("Delete", in: app)
        XCTAssertTrue(row.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Back"].exists)
    }

    // [control:gesture-list-opens]
    func testSettingsOpensTheGesturesAndTheKeys() {
        let app = launch("settings-keyboard-trackpad")
        for (row, content) in [("Gestures", "Scroll"), ("Arrange Keys", "Reset Toolbar to Defaults")] {
            button(row, in: app).tap()
            let element = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH %@", content)).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 10), "\(row) shows no \(content)")
            app.buttons.matching(identifier: "Close").allElementsBoundByIndex.last?.tap()
            XCTAssertTrue(element.waitForNonExistence(timeout: 10))
        }
    }

    private func openThisMac(in app: XCUIApplication) {
        let tools = app.buttons["workspace.toolButton"]
        XCTAssertTrue(tools.waitForExistence(timeout: 10))
        tools.tap()
        let mac = app.buttons["workspace.tool.mac"]
        XCTAssertTrue(mac.waitForExistence(timeout: 10))
        mac.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func button(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    private func tap(_ name: String, in app: XCUIApplication) {
        let element = app.buttons[name]
        XCTAssertTrue(element.waitForExistence(timeout: 10), "no \(name) button")
        element.tap()
    }

    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen]
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
