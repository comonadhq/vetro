import XCTest

@MainActor
final class SidebarUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    // [control:ipad-tap-selects]
    func testATapSelectsAMacAndReturnInTheSearchConnectsNothing() throws {
        try requirePad()
        let app = XCUIApplication.showing("lobby")
        let shown = app.staticTexts["lobby.shownMac"]
        XCTAssertTrue(shown.hasLabel("Studio Mac"))
        XCTAssertTrue(row("Studio Mac, Ready", in: app).appears())
        XCTAssertLessThan(row("Studio Mac, Ready", in: app).frame.maxX, shown.frame.minX)
        let connect = app.buttons["lobby.connect"].frame
        XCTAssertGreaterThan(connect.minX, shown.frame.maxX)
        XCTAssertTrue(app.frame.contains(connect))
        XCTAssertEqual(app.buttons.matching(identifier: "lobby.window").count, 4)

        let laptop = row("MacBook Pro, Asleep", in: app)
        laptop.tap()
        XCTAssertTrue(shown.hasLabel("MacBook Pro"))
        XCTAssertEqual(app.buttons.matching(identifier: "lobby.window").count, 0)
        XCTAssertTrue(laptop.isSelected)

        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("mac\n")
        let connecting = app.text(containing: "Connecting to")
        XCTAssertFalse(connecting.appears(within: 0.5), "a tap or Return in the search connected")
    }

    // [control:ipad-search-shows-mac] [control:ipad-card-connect] [control:ipad-card-mark]
    func testASearchAndACardStayWithTheirMac() throws {
        try requireFullRun()
        try requirePad()
        let app = XCUIApplication.showing("lobby")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.takesTaps())
        search.tap()
        search.typeText("mac icon")
        app.tap("function.hit.macKind")
        app.tap("MacBook Pro")
        XCTAssertTrue(app.staticTexts["lobby.shownMac"].hasLabel("MacBook Pro"))
        XCTAssertFalse(app.buttons["Close"].exists)

        try app.go(to: "lobby-no-network")
        let card = app.descendants(matching: .any)["lobby.sessionEnd"]
        XCTAssertTrue(card.appears())
        XCTAssertTrue(app.buttons["lobby.connect"].exists)
        XCTAssertFalse(app.buttons["lobby.sessionEnd.action"].exists)
        row("MacBook Pro, Asleep", in: app).tap()
        XCTAssertTrue(card.disappears())
        let marked = app.buttons.matching(
            NSPredicate(format: "identifier == 'lobby.mac' AND label ENDSWITH %@", ", Has a message")
        )
        XCTAssertEqual(marked.count, 1)
        XCTAssertTrue(marked.firstMatch.label.hasPrefix("Studio Mac, "))
        marked.firstMatch.tap()
        XCTAssertTrue(card.appears())
        XCTAssertEqual(marked.count, 0)

        try app.go(to: "lobby-reconnecting")
        let (connect, cancel) = (app.buttons["lobby.connect"], app.buttons["lobby.reconnection.cancel"])
        XCTAssertTrue(cancel.takesTaps())
        XCTAssertFalse(connect.exists)
        row("MacBook Pro", in: app).tap()
        XCTAssertTrue(connect.appears())
        XCTAssertFalse(cancel.exists)
        row("Studio Mac", in: app).tap()
        XCTAssertTrue(cancel.appears())
        cancel.tap()
        XCTAssertTrue(connect.appears())
        XCTAssertFalse(app.descendants(matching: .any)["lobby.reconnection"].exists)
    }

    // [control:ipad-voiceover]
    func testTheSidebarAndThePageOfAMacPassTheAudit() throws {
        try requireFullRun()
        try requirePad()
        continueAfterFailure = true
        for textSize in [TextSize.usual, .largest] {
            let app = XCUIApplication.showing("lobby", textSize: textSize)
            for screen in ["lobby", "lobby-no-network", "lobby-waiting"] {
                try app.go(to: screen)
                let isWaiting = screen == "lobby-waiting" && textSize == .largest
                let action = app.buttons[isWaiting ? "lobby.reconnection.cancel" : "lobby.connect"]
                XCTAssertTrue(action.appears(), screen)
                XCTAssertGreaterThanOrEqual(action.frame.height, 43.99)
                if isWaiting { XCTAssertTrue(action.isHittable) }
                try performStrictAudit(on: app, screen: "\(screen) on iPad")
            }
            guard textSize == .largest else { continue }
            try app.go(to: "lobby-reconnecting")
            let status = app.descendants(matching: .any)["lobby.reconnection"]
            let cancel = app.buttons["lobby.reconnection.cancel"]
            XCTAssertTrue(status.hasValue("Still looking. Your windows on the Mac stay open."))
            XCTAssertTrue(cancel.isHittable)
            XCTAssertGreaterThanOrEqual(cancel.frame.minY, status.frame.maxY)
        }
    }

    private func row(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'lobby.mac' AND label BEGINSWITH %@", label)).firstMatch
    }
}
