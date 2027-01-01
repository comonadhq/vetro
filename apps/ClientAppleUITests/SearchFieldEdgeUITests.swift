import XCTest

@MainActor
final class SearchFieldEdgeUITests: XCTestCase {
    private static let unreadable = 0.04
    private static let steps = 2

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:search-field-edge] [control:cleanup-bar-edge] [control:lower-bar-edge]
    func testNoLetterShowsBehindASearchFieldOrBelowALowerBar() throws {
        try requireFullRun()
        try requirePhone()
        let usual = XCUIApplication.showing("lobby-search")
        try checkTheSearchField(usual.searchFields.firstMatch, in: usual)
        try usual.go(to: "free-up-space")
        try checkTheBar(below: usual.buttons["cleanup.main"], in: usual)
        let commands = XCUIApplication.showing("workspace-commands")
        try checkTheSearchField(commands.searchFields["commands.searchField"], in: commands)

        let large = XCUIApplication.showing("lobby-empty", textSize: .large)
        try checkTheBar(below: large.buttons["lobby.trySampleMac"], in: large)
        try large.go(to: "upgrade")
        try checkTheBar(below: large.buttons["upgrade.buy"], in: large)
    }

    // [control:search-field-edge-ipad]
    func testNoNameShowsThroughTheSearchFieldOfAnIPad() throws {
        try requireFullRun()
        try requirePad()
        let app = XCUIApplication.showing("lobby-search")
        try checkTheSearchField(app.searchFields.firstMatch, in: app)
    }

    private func checkTheSearchField(_ field: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(field.appears())
        for step in 0 ... Self.steps {
            let text = field.frame
            let behind = CGRect(
                x: text.minX + text.width * 0.25,
                y: text.midY - 8,
                width: text.width * 0.7,
                height: 16
            )
            XCTAssertLessThan(try lightness(in: behind).difference, Self.unreadable, "behind, step \(step)")
            let rest = app.frame.maxY - text.midY
            if rest < 70 {
                let below = CGRect(x: text.minX, y: text.midY + 28, width: text.width * 0.25, height: rest - 30)
                XCTAssertLessThan(try lightness(in: below).difference, Self.unreadable, "below, step \(step)")
            }
            scroll(app, at: text.midX, by: 45)
        }
    }

    private func checkTheBar(below button: XCUIElement, in app: XCUIApplication) throws {
        XCTAssertTrue(button.appears())
        for step in 0 ... Self.steps {
            let bar = button.frame
            let gap = app.frame.maxY - bar.maxY
            let below = CGRect(
                x: bar.minX + 12,
                y: bar.maxY + gap * 0.2,
                width: bar.width - 24,
                height: gap * 0.3
            )
            XCTAssertLessThan(try lightness(in: below).difference, Self.unreadable, "\(button), step \(step)")
            scroll(app, at: app.frame.midX, by: 30)
        }
    }

    private func scroll(_ app: XCUIApplication, at x: CGFloat, by distance: CGFloat) {
        let start = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: x, dy: app.frame.height * 0.45))
        start.press(
            forDuration: 0.05,
            thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
            withVelocity: .slow,
            thenHoldForDuration: 0.3
        )
    }
}
