import XCTest

// [control:device-forms-voiceover] [control:gamepad-page-returns]
@MainActor
final class DeviceFormsUITests: XCTestCase {
    private static let minTargetPoints = 43.99

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testTheGamepadNamesItsControlsOpensItsPagesAndEnds() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("workspace-gamepad")
        try checkTheControls(in: app)
        try checkTheTools(in: app)

        let jump = app.descendants(matching: .any)["gamepad.a"]
        app.tap("workspace.tool.mac")
        XCTAssertTrue(app.scrollViews["workspace.macPanel"].appears())
        app.tap("Close")
        XCTAssertTrue(jump.appears())

        app.useVetroControls("Touch the Mac Picture")
        XCTAssertTrue(jump.disappears())
        app.useVetroControls("Show the Gamepad")
        XCTAssertTrue(jump.appears())

        app.useVetroControls("Gamepad Settings")
        let keys = app.staticTexts["Keys on the Mac"]
        XCTAssertTrue(keys.appears())
        let direct = app.switches["Use a Virtual Gamepad"].firstMatch
        direct.tap()
        XCTAssertTrue(keys.disappears())
        direct.tap()
        XCTAssertTrue(keys.appears())
        app.tap("Close")

        app.useVetroControls("workspace.gamepad.leave")
        XCTAssertTrue(jump.disappears())
    }

    func testTheBadgeStopsSimulatorFingers() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("workspace-simulator")
        let picture = app.otherElements["workspace.videoSurface"]
        XCTAssertTrue(picture.hasValue("Simulator Fingers"))
        let badge = app.buttons["workspace.mode.simulatorFingers"]
        XCTAssertEqual(badge.label, "Stop Simulator Fingers")
        XCTAssertGreaterThanOrEqual(badge.frame.height, Self.minTargetPoints)
        try performStrictAudit(on: app, screen: "workspace-simulator")
        XCTAssertTrue(badge.taps { !badge.exists })
        XCTAssertTrue(picture.hasValue("Touch"))
    }

    private func checkTheControls(in app: XCUIApplication) throws {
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
            XCTAssertTrue(control.appears(), "no \(name)")
            XCTAssertEqual(control.label, name)
            if let key {
                XCTAssertEqual(control.value as? String ?? "", key, name)
            }
        }
        XCTAssertFalse(app.buttons["Touch the Mac Picture"].exists)
        try performStrictAudit(on: app, screen: "workspace-gamepad")
    }

    private func checkTheTools(in app: XCUIApplication) throws {
        app.tap("workspace.toolButton")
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
            XCTAssertTrue(row.takesTaps(), "no \(name)")
            XCTAssertEqual(row.label, name)
            XCTAssertGreaterThanOrEqual(row.frame.height, Self.minTargetPoints, name)
        }
        XCTAssertFalse(app.buttons["workspace.tool.commands"].exists)
        try performStrictAudit(
            on: app,
            screen: "workspace-gamepad-fan",
            types: .vetro.subtracting(.elementDetection)
        )
    }
}
