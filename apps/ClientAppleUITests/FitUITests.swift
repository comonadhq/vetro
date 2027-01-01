import XCTest

@MainActor
final class FitUITests: XCTestCase {
    private static let name = UIDevice.current.userInterfaceIdiom == .pad ? "Fit to iPad" : "Fit to iPhone"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:fit-pill-hit]
    func testTheFitPillStandsFreeBesideTheVButton() throws {
        for hand in [[], ["--vetro-ui-test-left-handed"]] {
            let app = launch("workspace-fit-offer", arguments: hand)
            let pill = app.buttons["workspace.fitPill"]
            XCTAssertTrue(pill.waitForExistence(timeout: 10))
            XCTAssertEqual(pill.label, Self.name)
            XCTAssertTrue(pill.isHittable)
            XCTAssertGreaterThanOrEqual(pill.frame.height, 43.99)
            for other in ["workspace.toolButton", "workspace.zoomButton"] {
                XCTAssertFalse(pill.frame.intersects(app.buttons[other].frame), other)
            }
            try performStrictAudit(on: app, screen: "workspace-fit-offer")
        }
    }

    // [control:fit-message-undo]
    func testTheFittedPictureOffersUndo() throws {
        let app = launch("workspace-fitted")
        let undo = app.buttons["workspace.fitUndo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10))
        XCTAssertEqual(undo.label, "Undo")
        XCTAssertTrue(undo.isHittable)
        XCTAssertFalse(undo.frame.intersects(app.buttons["workspace.toolButton"].frame))
        try performStrictAudit(on: app, screen: "workspace-fitted")
    }

    // [control:windows-fit-first]
    func testWindowsStartsWithTheFit() throws {
        let app = launch("display-focus-off")
        let fit = app.switches["function.vetroDisplay"]
        XCTAssertTrue(fit.waitForExistence(timeout: 10))
        XCTAssertEqual(fit.label, Self.name)
        XCTAssertEqual(fit.value as? String, "0")
        XCTAssertTrue(fit.isHittable)
        XCTAssertLessThan(fit.frame.maxY, app.buttons["windows.one"].frame.minY)
        XCTAssertFalse(app.buttons["windows.textSize.large"].exists)
        try performStrictAudit(on: app, screen: "display-focus-off")
    }

    private func launch(_ screen: String, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen] + arguments
        app.launch()
        return app
    }
}
