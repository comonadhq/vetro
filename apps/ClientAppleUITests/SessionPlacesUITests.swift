import XCTest

// [control:session-message-hit]
@MainActor
final class SessionPlacesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    func testNavigationActionsAreVisibleWithoutOpeningAnotherMenu() {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "lobby-home"]
        app.launch()
        let settings = app.buttons["lobby.settingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        for name in ["lobby.settingsButton", "notifications.open", "lobby.addMacButton"] {
            let button = app.buttons[name]
            XCTAssertTrue(button.isHittable, name)
            XCTAssertGreaterThanOrEqual(button.frame.width, 44)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            if app.frame.width >= 600 {
                XCTAssertLessThan(button.frame.midX, app.frame.midX, name)
            }
        }
    }

    func testLargestTextKeepsControlNamesClearOfTheirIcons() {
        let app = largeText("workspace-fan")
        XCTAssertTrue(app.buttons["workspace.tool.keyboard"].waitForExistence(timeout: 10))
        let full = app.buttons["workspace.tool.full"]
        XCTAssertTrue(full.exists)
        XCTAssertGreaterThanOrEqual(full.frame.height, 44)
        for item in ["pointer", "touch", "split", "keyboard", "commands", "windows", "mac"] {
            let button = app.buttons["workspace.tool.\(item)"]
            let title = button.staticTexts.firstMatch
            XCTAssertTrue(title.exists, item)
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, item)
            for symbol in button.images.allElementsBoundByIndex {
                XCTAssertFalse(symbol.frame.intersects(title.frame), item)
            }
        }
    }

    func testWaitingAtLargestTextShowsOneReachableCancel() {
        let app = largeText("lobby-waiting")
        let status = app.descendants(matching: .any).matching(identifier: "lobby.reconnection")
        XCTAssertTrue(status.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(status.count, 1)
        XCTAssertEqual(status.firstMatch.label, "This device has no network.")
        let detail = "Vetro connects to Studio Mac again when the network returns."
        XCTAssertTrue(status.firstMatch.value as? String == detail || app.staticTexts[detail].exists)
        let cancel = app.buttons.matching(identifier: "lobby.reconnection.cancel")
        XCTAssertEqual(cancel.count, 1)
        XCTAssertTrue(cancel.firstMatch.isHittable)
        XCTAssertGreaterThanOrEqual(cancel.firstMatch.frame.height, 44)
        XCTAssertFalse(app.buttons["lobby.connect"].exists)
        cancel.firstMatch.tap()
        XCTAssertTrue(status.firstMatch.waitForNonExistence(timeout: 5))
    }

    private func largeText(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--vetro-ui-test-screen", screen,
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ]
        app.launch()
        return app
    }

    func testControlsOpenTheDeviceKeyboardWithoutShowingMacKeysFirst() {
        let app = XCUIApplication()
        app.launchArguments = [
            "--vetro-ui-test-screen", "workspace-phone-keyboard", "--vetro-ui-test-full-picture",
            "--vetro-ui-test-two-displays"
        ]
        app.launch()
        let controls = app.buttons["workspace.toolButton"]
        XCTAssertTrue(controls.waitForExistence(timeout: 10))
        let swap = app.buttons["workspace.swapKeyboard"]
        XCTAssertFalse(swap.exists)
        controls.tap()
        let keyboard = app.buttons["workspace.deviceKeyboard"]
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        XCTAssertEqual(
            keyboard.label,
            UIDevice.current.userInterfaceIdiom == .pad ? "iPad Keyboard" : "iPhone Keyboard"
        )
        for item in ["pointer", "touch", "split", "full", "keyboard", "commands", "windows", "mac"] {
            let row = app.buttons["workspace.tool.\(item)"]
            XCTAssertTrue(row.exists)
            XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        }
        XCTAssertTrue(app.buttons["workspace.display.1"].isSelected)
        XCTAssertEqual(app.buttons["workspace.tool.keyboard"].label, "Mac Keyboard")
        keyboard.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(swap.waitForExistence(timeout: 5))
        XCTAssertEqual(swap.label, "Mac Keyboard")
        swap.tap()
        let device = NSPredicate(
            format: "label == %@",
            UIDevice.current.userInterfaceIdiom == .pad
                ? "iPad Keyboard" : "iPhone Keyboard"
        )
        let changed = XCTNSPredicateExpectation(predicate: device, object: swap)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed)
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

    // [control:zoom-pill-hit]
    func testTheZoomPillGoesToTwoAndBackAtItsPlace() {
        for screen in ["workspace-split", "workspace-split-trackpad", "workspace-full-touch"] {
            let app = XCUIApplication()
            app.launchArguments = ["--vetro-ui-test-screen", screen]
            app.launch()
            let pill = app.buttons["workspace.zoomButton"]
            XCTAssertTrue(pill.waitForExistence(timeout: 10), screen)
            let place = pill.frame
            XCTAssertGreaterThanOrEqual(place.height, 44, screen)
            XCTAssertFalse(place.intersects(app.buttons["workspace.toolButton"].frame), screen)
            for value in ["2x", "1x"] {
                tapCenter(of: pill)
                let hasValue = NSPredicate(format: "value == %@", value)
                let shows = XCTNSPredicateExpectation(predicate: hasValue, object: pill)
                XCTAssertEqual(XCTWaiter.wait(for: [shows], timeout: 5), .completed, "\(screen) \(value)")
                XCTAssertEqual(pill.frame.midX, place.midX, accuracy: 1, screen)
                XCTAssertEqual(pill.frame.midY, place.midY, accuracy: 1, screen)
            }
        }
    }

    // [control:shortcut-bar-first-key-hit]
    func testCopyIsTheFirstKeyOfTheShortcutBar() {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "workspace-split"]
        app.launch()
        let copy = app.buttons["workspace.shortcut.copy"]
        XCTAssertTrue(copy.waitForExistence(timeout: 10))
        XCTAssertTrue(copy.isHittable)
        XCTAssertLessThan(copy.frame.minX, app.buttons["workspace.shortcut.paste"].frame.minX)
        XCTAssertLessThan(copy.frame.minX, app.buttons["workspace.editShortcutBar"].frame.minX)
    }

    // [control:mac-panel-form]
    func testThisMacHasOneRowHeightAndACloseButtonInTheCorner() {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "workspace-mac-panel"]
        app.launch()
        let first = app.buttons["Paste to Mac"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let row = app.scrollViews["workspace.macPanel"].buttons.allElementsBoundByIndex.map(\.frame)
            .filter { abs($0.midY - first.frame.midY) < 8 }
        XCTAssertGreaterThan(row.count, 2)
        for tile in row {
            XCTAssertEqual(tile.minY, first.frame.minY, accuracy: 0.1)
            XCTAssertEqual(tile.height, first.frame.height, accuracy: 0.1)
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

    // [control:mac-panel-over-full]
    func testThisMacOpensFullyOverTheFullPicture() {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "workspace-mac-panel", "--vetro-ui-test-full-picture"]
        app.launch()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        let panel = app.scrollViews["workspace.macPanel"]
        let grabber = app.buttons["Sheet Grabber"]
        if UIDevice.current.userInterfaceIdiom == .pad {
            XCTAssertTrue(grabber.waitForExistence(timeout: 10), "This Mac has no grabber on an iPad")
        }
        if grabber.exists {
            let top = panel.frame.minY
            grabber.tap()
            let isOpen = NSPredicate { _, _ in MainActor.assumeIsolated { panel.frame.minY < top - 60 } }
            let opens = XCTNSPredicateExpectation(predicate: isOpen, object: nil)
            XCTAssertEqual(XCTWaiter().wait(for: [opens], timeout: 10), .completed, "This Mac did not open fully")
        }
        XCTAssertTrue(settings.isHittable)
    }

    // [control:end-session-two-taps]
    func testEndSessionNeedsTwoTapsUprightAndOnItsSide() {
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let app = XCUIApplication()
            app.launchArguments = ["--vetro-ui-test-screen", "workspace-split"]
            app.launch()
            let controls = app.buttons["workspace.toolButton"]
            XCTAssertTrue(controls.waitForExistence(timeout: 20))
            tapCenter(of: controls)
            let end = app.buttons["workspace.disconnectButton"]
            XCTAssertTrue(end.waitForExistence(timeout: 5))
            XCTAssertTrue(end.isHittable)
            XCTAssertLessThan(end.frame.maxY, app.frame.maxY)
            tapCenter(of: end)
            XCTAssertTrue(app.buttons["lobby.settingsButton"].waitForExistence(timeout: 10))
        }
    }

    private func tapCenter(of element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
}
