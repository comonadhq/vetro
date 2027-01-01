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
        XCTAssertTrue(app.staticTexts["Ways to Studio Mac"].waitForExistence(timeout: 10))
        tap("Set Up", in: app)
        XCTAssertTrue(app.buttons["Back"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Mac Icon"].exists)
        tap("Back", in: app)
        XCTAssertTrue(app.staticTexts["Mac Icon"].waitForExistence(timeout: 10))
        tap("Close", in: app)
        XCTAssertTrue(app.otherElements["workspace.videoSurface"].waitForExistence(timeout: 10))
    }

    // [control:mac-tiles-page]
    func testThisMacShowsItsTilesInTheOneOrder() {
        let app = launch("workspace-mac-panel-simulator")
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let wanted = [
            "Paste to Mac", "Send Photos", "Send File", "Lock Mac", "Sleep Mac", "Tracking Speed", "Gestures",
            "Gamepad"
        ] + (isPad ? ["Draw With Pencil"] : []) + [
            "Simulator Fingers", "Care", "Mac Details", "Settings"
        ]
        let first = app.buttons["Paste to Mac"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        let tiles = app.scrollViews["workspace.macPanel"].buttons.allElementsBoundByIndex
            .map { (name: $0.label, frame: $0.frame) }
            .filter { $0.frame.minY > first.frame.minY - 1 }
            .sorted { ($0.frame.minY.rounded(), $0.frame.minX) < ($1.frame.minY.rounded(), $1.frame.minX) }
        XCTAssertEqual(tiles.map(\.name), wanted)
        XCTAssertTrue(app.buttons["Simulator Fingers"].isSelected)
        XCTAssertFalse(app.buttons["Gamepad"].isSelected)
    }

    // [control:mac-tiles-on]
    func testAModeThatIsOnShowsACheckMarkAndGoesOffWhenItCannotWork() throws {
        let app = launch("workspace-mac-panel-simulator", extraArguments: ["--vetro-ui-test-view-only"])
        let mode = app.buttons["Simulator Fingers"]
        let other = app.buttons["Gamepad"]
        XCTAssertTrue(mode.waitForExistence(timeout: 10))
        XCTAssertTrue(mode.isSelected && mode.isEnabled)
        XCTAssertFalse(other.isSelected || other.isEnabled)
        func corner(of tile: XCUIElement) -> CGRect {
            CGRect(x: tile.frame.maxX - 26, y: tile.frame.minY + 8, width: 18, height: 16)
        }
        XCTAssertGreaterThan(try lightness(in: corner(of: mode)).difference, 0.4)
        XCTAssertLessThan(try lightness(in: corner(of: other)).difference, 0.1)
    }

    // [control:first-screen-search-opens]
    func testFirstScreenSearchOpensTheHomeOfAFunction() throws {
        try skipOnIPad()
        let app = launch("lobby")
        search("appear", in: app)
        app.typeText("\n")
        let appearance = app.descendants(matching: .any)["settings.appearance"].firstMatch
        XCTAssertFalse(appearance.waitForExistence(timeout: 2), "Return opened a page")
        app.buttons["function.hit.appearance"].tap()
        XCTAssertTrue(appearance.waitForExistence(timeout: 10))
        tap("Close", in: app)

        search("connection check", in: app)
        XCTAssertEqual(app.buttons.matching(identifier: "function.hit.connectionCheck").count, 1)
        app.buttons["function.hit.connectionCheck"].tap()
        tap("MacBook Pro", in: app)
        XCTAssertTrue(app.staticTexts["Mac Icon"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["MacBook Pro"].exists)
        tap("Close", in: app)

        search("lock mac", in: app)
        let lock = app.buttons["function.hit.lockMac"]
        XCTAssertTrue(lock.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Vetro opens the Mac first, and then the function."].exists)
        XCTAssertTrue(app.buttons["lobby.menus"].label.contains("lock mac"))

        search("group of this mac", in: app)
        let group = app.buttons["function.hit.deviceGroupOfMac"].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        XCTAssertFalse(group.isEnabled)
    }

    // [control:first-screen-voice]
    func testEachMacSpeaksItsNameItsStateAndItsBattery() throws {
        try skipOnIPad()
        let app = launch("lobby")
        let rows = app.buttons.matching(identifier: "lobby.mac")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(
            rows.allElementsBoundByIndex.map(\.label),
            ["Studio Mac, Ready", "MacBook Pro, Asleep, Battery 82%, Charging"]
        )
        for name in ["Studio Mac", "MacBook Pro"] {
            let details = app.buttons["Details for \(name)"]
            XCTAssertGreaterThanOrEqual(min(details.frame.width, details.frame.height), 43.99)
        }
        XCTAssertGreaterThanOrEqual(rows.firstMatch.frame.height, 43.99)
    }

    // [control:first-screen-checking]
    func testCheckingMacsKeepOneRowEachUntilRetryIsAvailable() throws {
        try skipOnIPad()
        let app = launch("lobby-checking")
        let macs = app.buttons.matching(identifier: "lobby.mac")
        XCTAssertTrue(macs.element(boundBy: 1).waitForExistence(timeout: 10))
        let rows = macs.allElementsBoundByIndex
        XCTAssertEqual(Set(rows.map(\.label)), ["Studio Mac, Checking", "MacBook Pro, Checking"])
        let microphone = app.buttons["lobby.useAsMicrophone"].firstMatch
        let microphoneHeight = microphone.exists ? microphone.frame.height : 0
        XCTAssertLessThan(
            rows[1].frame.minY - rows[0].frame.maxY - microphoneHeight,
            rows[0].frame.height / 2
        )
        XCTAssertFalse(app.staticTexts["Contacting Tailscale"].exists)
        XCTAssertFalse(app.activityIndicators.firstMatch.exists)
        let retries = app.buttons.matching(NSPredicate(format: "label == 'Retry'"))
        XCTAssertFalse(retries.firstMatch.exists)
        XCTAssertTrue(retries.element(boundBy: 1).waitForExistence(timeout: 22))
    }

    // [control:first-screen-windows]
    func testTheCardOfAMacShowsItsWindows() throws {
        try skipOnIPad()
        let app = launch("lobby")
        let windows = app.buttons.matching(identifier: "lobby.window")
        XCTAssertTrue(windows.firstMatch.waitForExistence(timeout: 10))
        let mac = app.buttons.matching(identifier: "lobby.mac").firstMatch
        let rows = windows.allElementsBoundByIndex
        XCTAssertEqual(
            rows.map(\.label),
            ["Trip Plan, Notes", "Inbox, Mail", "Budget, Numbers", "Photos"]
        )
        for row in rows {
            XCTAssertGreaterThanOrEqual(row.frame.height, 43.99)
            XCTAssertLessThan(row.frame.height, mac.frame.height)
            XCTAssertGreaterThanOrEqual(row.frame.minY, mac.frame.maxY)
        }
        search("trip", in: app)
        XCTAssertTrue(app.buttons["Trip Plan, Studio Mac · Notes"].waitForExistence(timeout: 10))
        XCTAssertEqual(windows.count, 1)
    }

    // [control:start-page-says]
    func testTheStartPageSaysWhatHappens() {
        let app = launch("settings-start")
        func sentence(_ text: String) -> XCUIElement {
            app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        }
        XCTAssertTrue(app.buttons["The Last Mac"].waitForExistence(timeout: 10))
        XCTAssertFalse(sentence("Vetro opens").exists, "The default needs no sentence")
        app.buttons["start.mac"].tap()
        app.buttons["MacBook Pro"].firstMatch.tap()
        XCTAssertTrue(sentence("Vetro opens MacBook Pro.").waitForExistence(timeout: 10))
        app.buttons["start.screen"].tap()
        tap("Touch", in: app)
        XCTAssertTrue(app.buttons["Touch"].isSelected)
        tap("Back", in: app)
        XCTAssertTrue(sentence("Vetro opens MacBook Pro with Touch.").waitForExistence(timeout: 10))
    }

    // [control:view-only-keeps-tools]
    func testThisMacKeepsItsToolsInViewOnlyAndSaysWhy() {
        let app = launch("workspace-mac-panel-view-only")
        for name in ["Paste to Mac", "Send File", "Lock Mac", "Sleep Mac"] {
            let tool = app.buttons[name]
            XCTAssertTrue(tool.waitForExistence(timeout: 10), name)
            XCTAssertFalse(tool.isEnabled, name)
        }
        let sentence = "View-Only is on. Turn it off in Vetro on the Mac."
        let reason = NSPredicate(format: "label CONTAINS %@", sentence)
        XCTAssertTrue(app.descendants(matching: .any).matching(reason).firstMatch.exists)

        tap("workspace.care", in: app)
        XCTAssertTrue(button("Mac Resources", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(button("Mac Resources", in: app).isEnabled)
        for name in ["Free Up Space", "Remove App", "Update Vetro on this Mac"] {
            let tool = button(name, in: app)
            XCTAssertTrue(tool.exists, name)
            XCTAssertFalse(tool.isEnabled, name)
            XCTAssertTrue(tool.label.contains(sentence), tool.label)
        }
    }

    // [control:mac-care-page]
    func testCareOpensItsPageAndBackShowsTheTiles() throws {
        let app = launch("workspace-mac-panel")
        tap("workspace.care", in: app)
        let clean = button("Free Up Space", in: app)
        XCTAssertTrue(clean.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Settings"].exists)
        tap("Back", in: app)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 10))
        XCTAssertFalse(clean.exists)

        let care = launch("workspace-mac-care", extraArguments: AuditFixture.sheetArguments)
        XCTAssertTrue(button("Free Up Space", in: care).waitForExistence(timeout: 10))
        try performSheetAudit(on: care, screen: "workspace-mac-care")
    }

    // [control:dictation-in-controls]
    func testControlsStartDictationOnlyWithNoKeyboard() {
        for (screen, hasRow) in [("workspace-full-touch", true), ("workspace-split", false)] {
            let app = launch(screen)
            tap("workspace.toolButton", in: app)
            XCTAssertTrue(app.buttons["workspace.tool.commands"].waitForExistence(timeout: 10))
            let row = app.buttons["workspace.dictate"]
            XCTAssertEqual(row.exists, hasRow, screen)
            if hasRow {
                XCTAssertEqual(row.label, "Dictation")
                XCTAssertTrue(row.isEnabled)
            }
        }
    }

    // [control:commands-open-homes]
    func testCommandsOpenAHomeAndKeepABlockedFunctionOff() {
        let app = launch("workspace-split", extraArguments: ["--vetro-ui-test-view-only"])
        openTool("commands", in: app)
        let field = app.searchFields["commands.searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("gest")
        app.buttons["function.hit.gestures"].tap()
        XCTAssertTrue(app.staticTexts["Keyboard & Trackpad"].waitForExistence(timeout: 10))
        tap("Close", in: app)

        openTool("commands", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("sleep")
        let sleep = app.buttons["function.hit.sleepMac"]
        XCTAssertTrue(sleep.waitForExistence(timeout: 10))
        XCTAssertFalse(sleep.isEnabled)
    }

    // [control:client-ask-off-row]
    func testCommandsSayThatAskIsOffOnTheMac() {
        let app = launch("workspace-commands-ask-off")
        let ask = app.buttons["commands.composeAsk"]
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        XCTAssertEqual(ask.label, "Ask Vetro, Off on Studio Mac. Turn it on there in Vetro, Settings, Ask.")
        XCTAssertFalse(ask.isEnabled)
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
        app.cells.containing(.staticText, identifier: "Studio").firstMatch.swipeLeft()
        tap("Delete", in: app)
        XCTAssertTrue(row.waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Back"].exists)
    }

    // [control:gesture-list-opens]
    func testSettingsOpensTheGesturesAndTheKeys() {
        let app = launch("settings-keyboard-trackpad")
        for (row, content) in [("Gestures", "Scroll"), ("Arrange Keys", "Reset Keys to Defaults")] {
            button(row, in: app).tap()
            let element = app.descendants(matching: .any)
                .matching(NSPredicate(format: "label BEGINSWITH %@", content)).firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 10), "\(row) shows no \(content)")
            app.buttons.matching(identifier: "Close").allElementsBoundByIndex.last?.tap()
            XCTAssertTrue(element.waitForNonExistence(timeout: 10))
        }
    }

    private func skipOnIPad() throws {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        try XCTSkipIf(isPad, "SidebarUITests holds the first screen of an iPad.")
    }

    private func search(_ word: String, in app: XCUIApplication) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        if app.buttons["Clear search"].exists {
            app.buttons["Clear search"].tap()
        }
        field.tap()
        field.typeText(word)
    }

    private func openThisMac(in app: XCUIApplication) {
        openTool("mac", in: app)
    }

    private func openTool(_ name: String, in app: XCUIApplication) {
        let tools = app.buttons["workspace.toolButton"]
        XCTAssertTrue(tools.waitForExistence(timeout: 10))
        tools.tap()
        let tool = app.buttons["workspace.tool.\(name)"]
        XCTAssertTrue(tool.waitForExistence(timeout: 10))
        tool.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func button(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    private func tap(_ name: String, in app: XCUIApplication) {
        let element = app.buttons[name]
        XCTAssertTrue(element.waitForExistence(timeout: 10), "no \(name) button")
        element.tap()
    }

    private func launch(_ screen: String, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen] + extraArguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
