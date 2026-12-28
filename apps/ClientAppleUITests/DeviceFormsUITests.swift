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
        for name in ["Touch the Mac Picture", "Gamepad Settings", "Vetro Controls"] {
            let button = app.buttons[name]
            XCTAssertTrue(button.isHittable, name)
            XCTAssertGreaterThanOrEqual(button.frame.height, Self.minTargetPoints, name)
        }
        try performStrictAudit(on: app, screen: "workspace-gamepad")
    }

    func testTheGamepadHidesItsControlsAndShowsThemAgain() {
        let app = launch("workspace-gamepad")
        let trigger = app.descendants(matching: .any)["gamepad.rightTrigger"]
        XCTAssertTrue(trigger.waitForExistence(timeout: 10))
        app.buttons["Touch the Mac Picture"].tap()
        XCTAssertTrue(trigger.waitForNonExistence(timeout: 5))
        app.buttons["Show the Gamepad"].tap()
        XCTAssertTrue(trigger.waitForExistence(timeout: 5))
    }

    func testTheGamepadSheetPassesTheAudit() throws {
        let app = launch("workspace-gamepad", extraArguments: AuditFixture.sheetArguments)
        app.buttons["Touch the Mac Picture"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["gamepad.a"].waitForNonExistence(timeout: 5))
        app.buttons["Gamepad Settings"].tap()
        XCTAssertTrue(app.staticTexts["Keys on the Mac"].waitForExistence(timeout: 10))
        try performSheetAudit(on: app, screen: "workspace-gamepad-settings")
    }

    func testDirectGamepadHidesTheKeyMapAndRestoresIt() {
        let app = launch("workspace-gamepad")
        app.buttons["Gamepad Settings"].tap()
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

    private func launch(_ screen: String, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen] + extraArguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
