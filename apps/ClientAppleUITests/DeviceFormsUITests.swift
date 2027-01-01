import XCTest

// [control:device-forms-voiceover]
@MainActor
final class DeviceFormsUITests: XCTestCase {
    private static let minTargetPoints = 43.99

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testEachControlOfTheGamepadHasItsNameAndItsKey() throws {
        let app = launch("workspace-gamepad")
        let controls = [
            ("leftStick", "Left Stick", ""),
            ("rightStick", "Right Stick", ""),
            ("directions", "Direction Pad", ""),
            ("a", "Button A", "Space"),
            ("rightTrigger", "Right Trigger", "Left Click"),
            ("leftShoulder", "Left Shoulder", nil),
            ("options", "Options", nil),
            ("menu", "Menu", nil)
        ]
        for (id, name, key) in controls {
            let control = app.descendants(matching: .any)["gamepad.\(id)"]
            XCTAssertTrue(control.waitForExistence(timeout: 10), "no \(name)")
            XCTAssertEqual(control.label, name)
            if let key {
                XCTAssertEqual(control.value as? String ?? "", key, name)
            }
        }
        XCTAssertFalse(app.buttons["Touch the Mac Picture"].exists)
        try performStrictAudit(on: app, screen: "workspace-gamepad")

        app.buttons["Vetro Controls"].tap()
        let rows = [
            ("workspace.gamepad.leave", "Leave Gamepad"),
            ("workspace.gamepad.touches", "Touch the Mac Picture"),
            ("workspace.gamepad.settings", "Gamepad Settings"),
            ("workspace.tool.windows", "Windows"),
            ("workspace.tool.mac", "This Mac"),
            ("workspace.disconnectButton", "End Session")
        ]
        for (id, name) in rows {
            let row = app.buttons[id]
            XCTAssertTrue(row.waitForExistence(timeout: 5), "no \(name)")
            XCTAssertEqual(row.label, name)
            XCTAssertTrue(row.isHittable, name)
            XCTAssertGreaterThanOrEqual(row.frame.height, Self.minTargetPoints, name)
        }
        XCTAssertFalse(app.buttons["workspace.tool.commands"].exists)
        try performStrictAudit(
            on: app,
            screen: "workspace-gamepad-fan",
            types: .vetro.subtracting(.elementDetection)
        )
    }

    // [control:gamepad-page-returns]
    func testAPageOpensOverTheGamepadAndLeaveGamepadEndsIt() {
        let app = launch("workspace-gamepad")
        let jump = app.descendants(matching: .any)["gamepad.a"]
        XCTAssertTrue(jump.waitForExistence(timeout: 10))
        useVetroControls("workspace.tool.mac", in: app)
        XCTAssertTrue(app.scrollViews["workspace.macPanel"].waitForExistence(timeout: 5))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(jump.waitForExistence(timeout: 5))
        useVetroControls("workspace.gamepad.leave", in: app)
        XCTAssertTrue(jump.waitForNonExistence(timeout: 5))
    }

    func testTheGamepadHidesItsControlsAndShowsThemAgain() {
        let app = launch("workspace-gamepad")
        let trigger = app.descendants(matching: .any)["gamepad.rightTrigger"]
        XCTAssertTrue(trigger.waitForExistence(timeout: 10))
        useVetroControls("Touch the Mac Picture", in: app)
        XCTAssertTrue(trigger.waitForNonExistence(timeout: 5))
        useVetroControls("Show the Gamepad", in: app)
        XCTAssertTrue(trigger.waitForExistence(timeout: 5))
    }

    func testTheGamepadSheetPassesTheAudit() throws {
        let app = launch("workspace-gamepad", extraArguments: AuditFixture.sheetArguments)
        useVetroControls("Touch the Mac Picture", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["gamepad.a"].waitForNonExistence(timeout: 5))
        useVetroControls("Gamepad Settings", in: app)
        XCTAssertTrue(app.staticTexts["Keys on the Mac"].waitForExistence(timeout: 10))
        try performSheetAudit(on: app, screen: "workspace-gamepad-settings")
    }

    func testDirectGamepadHidesTheKeyMapAndRestoresIt() {
        let app = launch("workspace-gamepad")
        useVetroControls("Gamepad Settings", in: app)
        let direct = app.switches["Use a Virtual Gamepad"].firstMatch
        XCTAssertTrue(direct.waitForExistence(timeout: 5))
        let keys = app.staticTexts["Keys on the Mac"]
        XCTAssertTrue(keys.waitForExistence(timeout: 5))
        direct.tap()
        XCTAssertTrue(keys.waitForNonExistence(timeout: 5))
        direct.tap()
        XCTAssertTrue(keys.waitForExistence(timeout: 5))
    }

    func testTheBadgeStopsSimulatorFingers() throws {
        let app = launch("workspace-simulator")
        let picture = app.otherElements["workspace.videoSurface"]
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        XCTAssertEqual(picture.value as? String, "Simulator Fingers")
        let badge = app.buttons["workspace.mode.simulatorFingers"]
        XCTAssertEqual(badge.label, "Stop Simulator Fingers")
        XCTAssertGreaterThanOrEqual(badge.frame.height, Self.minTargetPoints)
        try performStrictAudit(on: app, screen: "workspace-simulator")

        for _ in 1 ... 5 where !badge.waitForNonExistence(timeout: 1) {
            badge.tap()
        }
        XCTAssertFalse(badge.exists)
        XCTAssertEqual(picture.value as? String, "Touch")
    }

    private func useVetroControls(_ name: String, in app: XCUIApplication) {
        let row = app.buttons[name]
        app.buttons["Vetro Controls"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "no \(name)")
        row.tap()
    }

    private func launch(_ screen: String, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen] + extraArguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
