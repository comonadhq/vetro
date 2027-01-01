import XCTest

@MainActor
final class SessionPlacesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:keyboard-gesture-pulls] [control:zoom-pill-hit]
    func testTheTrackpadTheKeysAndTheZoomStandReady() throws {
        try requirePhone()
        let app = XCUIApplication.showing("workspace-split")
        let picture = app.otherElements["workspace.videoSurface"]
        XCTAssertTrue(picture.hasValue("Pointer"))
        XCTAssertEqual(picture.label, "Studio Mac screen")
        XCTAssertEqual(app.otherElements["workspace.trackpadSurface"].label, "Trackpad")
        let controls = app.buttons["workspace.toolButton"]
        let pill = app.buttons["workspace.zoomButton"]
        XCTAssertTrue(pill.takesTaps())
        XCTAssertFalse(pill.frame.intersects(controls.frame))
        for value in ["2x", "1x"] {
            pill.tapCenter()
            XCTAssertTrue(pill.hasValue(value), value)
        }

        let space = app.buttons["Space"]
        let handle = app.buttons["workspace.keyboardHandle"].firstMatch
        XCTAssertTrue(space.exists)
        XCTAssertEqual(handle.label, "Hide Keyboard")
        pull(handle, by: 200)
        XCTAssertTrue(space.disappears(), "a pull on the handle did not hide the keys")
        XCTAssertFalse(handle.exists)
        pull(controls, by: -30)
        XCTAssertFalse(space.exists, "a short pull showed the keys")
        XCTAssertFalse(app.buttons["workspace.tool.pointer"].exists, "a pull opened the tools")
        pull(controls, by: -200)
        XCTAssertTrue(space.appears(), "a pull on V did not show the keys")
        handle.tap()
        XCTAssertTrue(space.disappears(), "a tap on the handle did not hide the keys")
    }

    // [control:end-session-two-taps]
    func testEndSessionNeedsTwoTaps() throws {
        try requirePhone()
        let app = XCUIApplication.showing("workspace-split")
        app.buttons["workspace.toolButton"].tapCenter()
        let end = app.buttons["workspace.disconnectButton"]
        XCTAssertTrue(end.takesTaps())
        XCTAssertEqual(end.label, "End Session")
        XCTAssertLessThan(end.frame.maxY, app.frame.maxY)
        end.tapCenter()
        XCTAssertTrue(app.buttons["lobby.settingsButton"].appears())
        XCTAssertTrue(app.otherElements["workspace.videoSurface"].disappears())
    }

    func testTheControlsNameEachToolAndOpenBothKeyboards() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("workspace-fan", ["--vetro-ui-test-two-displays"])
        for (tool, name) in [
            "pointer": "Pointer", "touch": "Touch", "split": "Split View", "full": "Full Picture",
            "keyboard": "Keyboard", "commands": "Commands", "windows": "Windows", "mac": "This Mac"
        ] {
            XCTAssertTrue(app.buttons["workspace.tool.\(tool)"].hasLabel(name), "no \(name) tool")
        }
        XCTAssertTrue(app.buttons["workspace.tool.pointer"].isSelected)
        XCTAssertFalse(app.buttons["workspace.tool.touch"].isSelected)
        let keys = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "workspace.key."))
        let picture = app.otherElements["workspace.videoSurface"]
        XCTAssertEqual(keys.count, 0, "VoiceOver reaches the keys behind the controls")
        XCTAssertFalse(picture.exists)
        let controls = app.buttons["workspace.toolButton"]
        controls.tap()
        XCTAssertTrue(keys.firstMatch.appears())
        XCTAssertTrue(picture.appears())
        app.useVetroControls("workspace.tool.touch")
        XCTAssertTrue(controls.hasValue("Touch"))
        XCTAssertFalse(app.buttons["workspace.tool.pointer"].exists)

        controls.tap()
        let other = app.buttons["workspace.display.2"]
        XCTAssertTrue(other.hasLabel("Built-in Display"))
        XCTAssertTrue(app.buttons["workspace.display.1"].isSelected)
        other.tap()
        XCTAssertTrue(other.disappears())
        XCTAssertFalse(app.buttons["workspace.tool.windows"].exists)

        let full = XCUIApplication.showing(
            "workspace-phone-keyboard",
            ["--vetro-ui-test-full-picture", "--vetro-ui-test-two-displays"]
        )
        let swap = full.buttons["workspace.swapKeyboard"]
        XCTAssertFalse(swap.exists)
        full.tap("workspace.toolButton")
        XCTAssertTrue(full.buttons["workspace.tool.keyboard"].hasLabel("Mac Keyboard"))
        let keyboard = full.buttons["workspace.deviceKeyboard"]
        XCTAssertTrue(keyboard.hasLabel("iPhone Keyboard"))
        keyboard.tap()
        XCTAssertTrue(keyboard.disappears())
        XCTAssertTrue(swap.hasLabel("Mac Keyboard"))
        swap.tap()
        XCTAssertTrue(swap.hasLabel("iPhone Keyboard"))
    }

    // [control:session-message-hit] [control:mac-panel-form]
    func testAMessageAndTheToolsStayFreeAtTheLargestText() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("surface-notice", textSize: .largest)
        let controls = app.buttons["workspace.toolButton"]
        XCTAssertTrue(controls.hasValue("Pointer"))
        XCTAssertTrue(app.buttons["Dismiss"].exists, "no message")
        controls.tapCenter()
        let touch = app.buttons["workspace.tool.touch"]
        XCTAssertTrue(touch.appears(), "the message took the tap for the V button")
        for item in ["pointer", "touch", "split", "keyboard", "commands", "windows", "mac"] {
            let button = app.buttons["workspace.tool.\(item)"]
            let title = button.staticTexts.firstMatch
            XCTAssertTrue(title.exists, item)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, item)
            for symbol in button.images.allElementsBoundByIndex {
                XCTAssertFalse(symbol.frame.intersects(title.frame), item)
            }
        }
        touch.tapCenter()
        XCTAssertTrue(touch.disappears(), "the message took the tap for the tool")
        XCTAssertTrue(controls.hasValue("Touch"))

        try app.go(to: "workspace-mac-panel")
        let close = app.buttons["Close"].firstMatch
        let name = app.staticTexts["Studio Mac"].firstMatch
        XCTAssertTrue(close.appears())
        XCTAssertTrue(name.appears())
        XCTAssertTrue(holds { abs(close.frame.minY - name.frame.minY) <= 1 }, "Close left the corner of This Mac")
    }

    // [control:mac-panel-over-full]
    func testThisMacOpensFullyOverTheFullPictureOfAnIPad() throws {
        try requireFullRun()
        try requirePad()
        let app = XCUIApplication.showing("workspace-mac-panel", ["--vetro-ui-test-full-picture"])
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.appears())
        let panel = app.scrollViews["workspace.macPanel"]
        let grabber = app.buttons["Sheet Grabber"]
        XCTAssertTrue(grabber.appears(), "This Mac has no grabber on an iPad")
        let top = panel.frame.minY
        grabber.tap()
        XCTAssertTrue(holds { panel.frame.minY < top - 60 }, "This Mac did not open fully")
        XCTAssertTrue(settings.isHittable)
    }

    private func pull(_ element: XCUIElement, by distance: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = start.withOffset(CGVector(dx: 0, dy: distance))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: 200, thenHoldForDuration: 0.2)
    }
}
