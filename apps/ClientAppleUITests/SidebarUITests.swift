import XCTest

@MainActor
final class SidebarUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        try XCTSkipUnless(isPad, "An iPhone shows the list of the Macs.")
    }

    // [control:ipad-tap-selects]
    func testATapSelectsAMacAndReturnInTheSearchConnectsNothing() {
        let app = launch("lobby")
        let shown = app.staticTexts["lobby.shownMac"]
        XCTAssertTrue(shown.waitForExistence(timeout: 10))
        XCTAssertEqual(shown.label, "Studio Mac")
        XCTAssertLessThan(row("Studio Mac, Ready", in: app).frame.maxX, shown.frame.minX)
        let connect = app.buttons["lobby.connect"].frame
        XCTAssertGreaterThan(connect.minX, shown.frame.maxX)
        XCTAssertGreaterThan(app.frame.maxX - connect.maxX, 0)
        XCTAssertLessThan(app.frame.maxX - connect.maxX, 40)
        XCTAssertTrue(connect.minY < shown.frame.midY && shown.frame.midY < connect.maxY)
        XCTAssertEqual(app.buttons.matching(identifier: "lobby.window").count, 4)

        row("MacBook Pro, Asleep", in: app).tap()
        XCTAssertTrue(shown.wait(for: \.label, toEqual: "MacBook Pro", timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "lobby.window").count, 0)
        XCTAssertFalse(connecting(in: app).exists)
        XCTAssertTrue(row("MacBook Pro, Asleep", in: app).isSelected)

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("mac\n")
        XCTAssertFalse(connecting(in: app).waitForExistence(timeout: 2), "Return in the search connected")
    }

    // [control:ipad-search-shows-mac]
    func testAFunctionOfOneMacSelectsTheMacAndOpensNoSheet() {
        let app = launch("lobby")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("mac icon")
        app.buttons["function.hit.macKind"].tap()
        app.buttons["MacBook Pro"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["lobby.shownMac"].wait(for: \.label, toEqual: "MacBook Pro", timeout: 10))
        XCTAssertFalse(app.buttons["Close"].exists)
    }

    // [control:ipad-selected-row]
    func testTheTextOfTheSelectedRowIsEasyToRead() throws {
        let app = launch("lobby")
        for name in ["Studio Mac", "MacBook Pro"] {
            let mac = app.buttons.matching(
                NSPredicate(format: "identifier == 'lobby.mac' AND label BEGINSWITH %@", name)
            ).firstMatch
            XCTAssertTrue(mac.waitForExistence(timeout: 10))
            mac.tap()
            XCTAssertTrue(app.staticTexts["lobby.shownMac"].wait(for: \.label, toEqual: name, timeout: 10))
            let frame = mac.frame
            let state = CGRect(
                x: frame.minX + frame.width * 0.28,
                y: frame.midY,
                width: frame.width * 0.6,
                height: frame.height * 0.35
            )
            XCTAssertGreaterThan(try lightness(in: state).contrastRatio, 4.5, name)
        }
    }

    // [control:ipad-card-connect]
    func testTheCardHasNoSecondConnect() {
        let app = launch("lobby-no-network")
        XCTAssertTrue(app.descendants(matching: .any)["lobby.sessionEnd"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["lobby.connect"].exists)
        XCTAssertFalse(app.buttons["lobby.sessionEnd.action"].exists)
    }

    // [control:ipad-card-mark]
    func testTheCardStaysOnThePageOfItsMac() {
        let app = launch("lobby-no-network")
        let card = app.descendants(matching: .any)["lobby.sessionEnd"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))

        row("MacBook Pro, Asleep", in: app).tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10))
        let marked = app.buttons.matching(
            NSPredicate(format: "identifier == 'lobby.mac' AND label ENDSWITH %@", ", Has a message")
        )
        XCTAssertEqual(marked.count, 1)
        XCTAssertTrue(marked.firstMatch.label.hasPrefix("Studio Mac, "))

        marked.firstMatch.tap()
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertEqual(marked.count, 0)
    }

    func testReconnectingAtLargestTextPutsCancelBelowTheStatus() {
        let app = launch("lobby-reconnecting", extraArguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
        ])
        let status = app.descendants(matching: .any)["lobby.reconnection"]
        let cancel = app.buttons["lobby.reconnection.cancel"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertTrue(cancel.isHittable)
        XCTAssertGreaterThanOrEqual(cancel.frame.minY, status.frame.maxY)
        XCTAssertEqual(status.value as? String, "Still looking. Your windows on the Mac stay open.")
    }

    // [control:ipad-voiceover]
    func testSidebarAndPageOfAMacVoiceOverAudit() throws {
        continueAfterFailure = true
        for textSize in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            for screen in ["lobby", "lobby-search", "lobby-no-network", "lobby-waiting"] {
                let app = launch(screen, extraArguments: ["-UIPreferredContentSizeCategoryName", textSize])
                let waiting = screen == "lobby-waiting" && textSize == "UICTContentSizeCategoryAccessibilityXXXL"
                let action = app.buttons[waiting ? "lobby.reconnection.cancel" : "lobby.connect"]
                XCTAssertTrue(action.waitForExistence(timeout: 10))
                XCTAssertGreaterThanOrEqual(action.frame.height, 43.99)
                if waiting { XCTAssertTrue(action.isHittable) }
                try performStrictAudit(on: app, screen: "\(screen) on iPad")
            }
        }
    }

    private func row(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'lobby.mac' AND label BEGINSWITH %@", label)).firstMatch
    }

    private func connecting(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts["Connecting to MacBook Pro..."]
    }

    private func launch(_ screen: String, extraArguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen] + extraArguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
