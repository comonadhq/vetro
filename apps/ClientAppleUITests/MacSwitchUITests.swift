import XCTest

@MainActor
final class MacSwitchUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:switch-mac-unreachable]
    func testAnUnreachableMacShowsItsReasonAndDoesNothing() {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "workspace-mac-choices"]
        app.launch()
        let ready = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "MacBook Pro")).firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 20))
        XCTAssertTrue(ready.label.contains("Ready"))

        let isServer = NSPredicate(format: "label BEGINSWITH %@", "Server")
        let server = app.descendants(matching: .any).matching(isServer).firstMatch
        XCTAssertTrue(server.exists)
        XCTAssertTrue(server.label.contains("Server does not answer on this network."))
        XCTAssertEqual(app.buttons.matching(isServer).count, 0)
        server.tap()
        XCTAssertTrue(ready.exists)

        let present = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Studio Mac, ")).firstMatch
        XCTAssertTrue(present.isSelected)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Studio Mac, ")).count, 0)
    }
}
