import XCTest

@MainActor
final class FunctionHomesUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:mac-panel-opens-homes] [control:mac-care-page] [control:mac-panel-form]
    func testThisMacOpensItsPagesAndComesBack() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("workspace-mac-panel")
        let first = app.buttons["Paste to Mac"]
        XCTAssertTrue(first.appears())
        let row = app.scrollViews["workspace.macPanel"].buttons.allElementsBoundByIndex.map(\.frame)
            .filter { abs($0.midY - first.frame.midY) < 8 }
        XCTAssertGreaterThan(row.count, 2)
        for tile in row {
            XCTAssertEqual(tile.minY, first.frame.minY, accuracy: 0.1)
            XCTAssertEqual(tile.height, first.frame.height, accuracy: 0.1)
        }

        let clean = app.button(startingWith: "Free Up Space")
        app.tap("workspace.care")
        XCTAssertTrue(clean.appears())
        XCTAssertFalse(app.buttons["Settings"].exists)
        app.tap("Back")
        XCTAssertTrue(clean.disappears())

        app.tap("Settings")
        XCTAssertTrue(app.staticTexts["Tailscale"].appears())
        app.tap("Close")
        app.useVetroControls("workspace.tool.mac")
        app.tap("Mac Details")
        XCTAssertTrue(app.staticTexts["Ways to Studio Mac"].appears())
        app.tap("Set Up")
        XCTAssertTrue(app.buttons["Back"].appears())
        XCTAssertFalse(app.staticTexts["Mac Icon"].exists)
        app.tap("Back")
        XCTAssertTrue(app.staticTexts["Mac Icon"].appears())
        app.tap("Close")
        XCTAssertTrue(app.otherElements["workspace.videoSurface"].appears())
    }

    // [control:first-screen-search-opens] [control:first-screen-windows]
    func testTheSearchOfTheFirstScreenOpensTheHomeOfAFunction() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("lobby")
        let windows = app.buttons.matching(identifier: "lobby.window")
        XCTAssertTrue(windows.firstMatch.appears())
        XCTAssertEqual(
            windows.allElementsBoundByIndex.map(\.label),
            ["Trip Plan, Notes", "Inbox, Mail", "Budget, Numbers", "Photos"]
        )

        search("appear\n", in: app)
        app.tap("function.hit.appearance")
        XCTAssertTrue(app.descendants(matching: .any)["settings.appearance"].firstMatch.appears())
        app.tap("Close")

        search("connection check", in: app)
        let check = app.buttons.matching(identifier: "function.hit.connectionCheck")
        XCTAssertTrue(check.firstMatch.appears())
        XCTAssertEqual(check.count, 1)
        check.firstMatch.tap()
        app.tap("MacBook Pro")
        XCTAssertTrue(app.staticTexts["Mac Icon"].appears())
        XCTAssertTrue(app.staticTexts["MacBook Pro"].exists)
        app.tap("Close")

        search("lock mac", in: app)
        XCTAssertTrue(app.buttons["function.hit.lockMac"].appears())
        XCTAssertTrue(app.staticTexts["Vetro opens the Mac first, and then the function."].exists)
        XCTAssertTrue(app.buttons["lobby.menus"].label.contains("lock mac"))

        search("group of this mac", in: app)
        let group = app.buttons["function.hit.deviceGroupOfMac"].firstMatch
        XCTAssertTrue(group.appears())
        XCTAssertFalse(group.isEnabled)
    }

    // [control:view-only-keeps-tools] [control:commands-open-homes]
    func testViewOnlyKeepsTheToolsOffAndSaysWhy() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("workspace-split", ["--vetro-ui-test-view-only"])
        XCTAssertTrue(app.buttons["workspace.toolButton"].hasValue("View-Only is on."))
        XCTAssertFalse(app.buttons["workspace.key.dictation"].exists)
        XCTAssertFalse(app.buttons["workspace.shortcut.copy"].exists)
        XCTAssertTrue(app.buttons["workspace.zoomButton"].isHittable)
        let title = app.descendants(matching: .any)["workspace.blockedPanel.title"]
        XCTAssertEqual(title.label, "You can only watch.")
        try performStrictAudit(on: app, screen: "workspace-split-view-only")

        let field = app.searchFields["commands.searchField"]
        app.useVetroControls("workspace.tool.commands")
        XCTAssertTrue(field.appears())
        field.typeText("gest")
        app.tap("function.hit.gestures")
        XCTAssertTrue(app.staticTexts["Keyboard & Trackpad"].appears())
        app.tap("Close")
        app.useVetroControls("workspace.tool.commands")
        XCTAssertTrue(field.appears())
        field.typeText("sleep")
        let sleep = app.buttons["function.hit.sleepMac"]
        XCTAssertTrue(sleep.appears())
        XCTAssertFalse(sleep.isEnabled)

        let panel = XCUIApplication.showing("workspace-mac-panel-view-only")
        for name in ["Paste to Mac", "Send File", "Lock Mac", "Sleep Mac"] {
            let tool = panel.buttons[name]
            XCTAssertTrue(tool.appears(), name)
            XCTAssertFalse(tool.isEnabled, name)
        }
        let sentence = "View-Only is on. Turn it off in Vetro on the Mac."
        XCTAssertTrue(panel.text(containing: sentence).exists)
        panel.tap("workspace.care")
        let resources = panel.button(startingWith: "Mac Resources")
        XCTAssertTrue(resources.appears())
        XCTAssertTrue(resources.isEnabled)
        for name in ["Free Up Space", "Remove App", "Update Vetro on this Mac"] {
            let tool = panel.button(startingWith: name)
            XCTAssertTrue(tool.exists, name)
            XCTAssertFalse(tool.isEnabled, name)
            XCTAssertTrue(tool.label.contains(sentence), tool.label)
        }
    }

    private func search(_ words: String, in app: XCUIApplication) {
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.takesTaps())
        if app.buttons["Clear search"].exists {
            app.buttons["Clear search"].tap()
        }
        field.tap()
        field.typeText(words)
    }
}
