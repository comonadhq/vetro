import XCTest

@MainActor
final class HeldMacUITests: XCTestCase {
    private static let screens = [
        "workspace-held", "workspace-held-long", "workspace-held-offline", "workspace-held-plain"
    ]

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:held-voiceover]
    func testTheHeldPageHasOneCardAndNoControlOfTheMac() throws {
        for screen in Self.screens {
            let app = launch(screen)
            XCTAssertTrue(app.buttons["workspace.showMacs"].waitForExistence(timeout: 10), screen)
            for control in ["workspace.videoSurface", "workspace.trackpadSurface", "workspace.toolButton"] {
                XCTAssertFalse(app.descendants(matching: .any)[control].exists, "\(control) shows on \(screen)")
            }
            try performStrictAudit(on: app, screen: screen)
            app.terminate()
        }
    }

    // [control:held-show-macs]
    func testShowMyMacsOpensTheListAtTheLargestText() {
        let app = launch(
            "workspace-held",
            arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        )
        let button = app.buttons["workspace.showMacs"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        if !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable)
        button.tap()
        let status = app.descendants(matching: .any)["lobby.reconnection"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
    }

    private func launch(_ screen: String, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", screen] + arguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
