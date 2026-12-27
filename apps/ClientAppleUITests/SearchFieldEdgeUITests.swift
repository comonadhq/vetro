import XCTest

@MainActor
final class SearchFieldEdgeUITests: XCTestCase {
    private static let unreadable = 0.04

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:search-field-edge]
    func testNoLetterShowsBehindOrBelowASearchField() throws {
        for screen in ["lobby-search", "workspace-commands"] {
            let app = XCUIApplication()
            app.launchArguments = ["--vetro-ui-test-screen", screen]
            app.launch()
            let field = screen == "lobby-search"
                ? app.searchFields.firstMatch
                : app.searchFields["commands.searchField"]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            for step in 1 ... 6 {
                let page = app.frame
                let text = field.frame
                let middle = text.midY
                let behind = CGRect(
                    x: text.minX + text.width * 0.25,
                    y: middle - 8,
                    width: text.width * 0.7,
                    height: 16
                )
                XCTAssertLessThan(
                    try lightness(in: behind).difference,
                    Self.unreadable,
                    "\(screen), step \(step), behind"
                )
                if page.maxY - middle < 70 {
                    let below = CGRect(
                        x: text.minX,
                        y: middle + 28,
                        width: text.width * 0.25,
                        height: page.maxY - middle - 30
                    )
                    XCTAssertLessThan(
                        try lightness(in: below).difference,
                        Self.unreadable,
                        "\(screen), step \(step), below"
                    )
                }
                scroll(app, at: text.midX, by: 45)
            }
        }
    }

    // [control:cleanup-bar-edge]
    func testNoLetterShowsBehindTheBarOfFreeUpSpace() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "free-up-space"]
        app.launch()
        let button = app.buttons["cleanup.main"]
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        let sentence = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'moves to the Trash'")).firstMatch
        for step in 1 ... 3 {
            let page = app.frame
            let left = page.width * 0.05
            let beside = CGRect(x: left, y: sentence.frame.midY - 8, width: page.width * 0.2, height: 16)
            let below = CGRect(
                x: left,
                y: button.frame.maxY + 10,
                width: page.width * 0.25,
                height: page.maxY - button.frame.maxY - 12
            )
            for (place, area) in [("beside", beside), ("below", below)] {
                XCTAssertLessThan(try lightness(in: area).difference, Self.unreadable, "step \(step), \(place)")
            }
            scroll(app, at: page.midX, by: 30)
        }
    }

    // [control:lower-bar-edge]
    func testNoLetterShowsBelowTheOtherLowerBars() throws {
        let bars = [
            ("lobby-empty", "lobby.scanButton"),
            ("upgrade", "upgrade.buy"),
            ("workspace-mac-panel", "workspace.disconnectButton")
        ]
        for (screen, name) in bars {
            let app = XCUIApplication()
            app.launchArguments = [
                "--vetro-ui-test-screen", screen,
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"
            ]
            app.launch()
            let button = app.buttons[name]
            XCTAssertTrue(button.waitForExistence(timeout: 20), screen)
            let panel = app.scrollViews["workspace.macPanel"]
            for step in 1 ... 3 {
                let bar = button.frame
                let gap = min(app.frame.maxY, panel.exists ? panel.frame.maxY : .infinity) - bar.maxY
                let corner = CGPoint(x: bar.minX + 12, y: bar.maxY + gap * 0.2)
                let below = CGRect(origin: corner, size: CGSize(width: bar.width * 0.3, height: gap * 0.45))
                XCTAssertLessThan(try lightness(in: below).difference, Self.unreadable, "\(screen), step \(step)")
                scroll(app, at: app.frame.midX, by: 30)
            }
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
