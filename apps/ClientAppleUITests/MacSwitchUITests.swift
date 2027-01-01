import XCTest

@MainActor
final class MacSwitchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:switch-mac-unreachable]
    func testAReadyMacOpensAndAnUnreachableMacSaysWhy() throws {
        try requirePhone()
        let app = XCUIApplication.showing("workspace-mac-choices")
        let ready = app.button(startingWith: "MacBook Pro")
        XCTAssertTrue(ready.appears())
        XCTAssertTrue(ready.label.contains("Ready"))

        let isServer = NSPredicate(format: "label BEGINSWITH %@", "Server")
        let server = app.descendants(matching: .any).matching(isServer).firstMatch
        XCTAssertTrue(server.label.contains("Server doesn’t answer on this network."))
        XCTAssertEqual(app.buttons.matching(isServer).count, 0)
        server.tap()
        XCTAssertTrue(ready.exists)

        let isPresent = NSPredicate(format: "label BEGINSWITH %@", "Studio Mac, ")
        XCTAssertTrue(app.descendants(matching: .any).matching(isPresent).firstMatch.isSelected)
        XCTAssertEqual(app.buttons.matching(isPresent).count, 0)

        ready.tap()
        XCTAssertTrue(app.scrollViews["workspace.macPanel"].disappears())
        XCTAssertTrue(app.text(containing: "MacBook Pro").appears(), "the other Mac did not open")
    }
}
