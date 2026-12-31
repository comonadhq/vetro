import XCTest

@MainActor
final class SampleMacUITests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
    }

    // [control:sample-journey]
    func testAPersonWithNoMacTriesTheSampleAndComesBackToTheSetup() {
        let app = launch("lobby-empty")
        app.buttons["lobby.trySampleMac"].tap()
        let badge = app.buttons["workspace.mode.sample"]
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["workspace.guideCard.text"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts.firstMatch.exists)

        app.buttons["workspace.toolButton"].tap()
        app.buttons["workspace.tool.mac"].tap()
        let setUp = app.buttons["sample.setUpMac"]
        XCTAssertTrue(setUp.waitForExistence(timeout: 10))
        setUp.tap()
        XCTAssertTrue(app.staticTexts["That was a sample. Now connect your own Mac."].waitForExistence(timeout: 10))
        XCTAssertFalse(badge.exists)

        app.buttons["lobby.trySampleMac"].tap()
        XCTAssertTrue(badge.waitForExistence(timeout: 10))
        badge.tap()
        XCTAssertTrue(app.buttons["lobby.scanButton"].waitForExistence(timeout: 10))
    }

    // [control:sample-badge-stays]
    func testTheBadgeStaysInReachInEachDirectionAndAtTheLargestText() async throws {
        for textSize in ["UICTContentSizeCategoryL", "UICTContentSizeCategoryAccessibilityXXXL"] {
            for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
                XCUIDevice.shared.orientation = orientation
                let app = launch("sample-mac", textSize: textSize)
                let badge = app.buttons["workspace.mode.sample"]
                XCTAssertTrue(badge.waitForExistence(timeout: 10), textSize)
                try await Task.sleep(for: .seconds(5))
                XCTAssertTrue(badge.isHittable, "\(textSize) \(orientation.rawValue)")
                XCTAssertTrue(app.windows.firstMatch.frame.contains(badge.frame), "\(badge.frame)")
                XCTAssertFalse(badge.frame.intersects(app.buttons["workspace.toolButton"].frame))
            }
        }
    }

    // [control:sample-voiceover]
    func testTheSamplePagesPassTheVoiceOverAudit() throws {
        for screen in ["sample-mac", "sample-notice", "lobby-after-sample"] {
            try performStrictAudit(on: launch(screen), screen: screen)
        }
        let page = launch("sample-own-mac")
        let row = page.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Commands, Finds and runs a menu command of the Mac app."))
        XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 10))
        let showsTheMacBehind = UIDevice.current.userInterfaceIdiom == .pad
        try performStrictAudit(
            on: page,
            screen: "sample-own-mac",
            types: showsTheMacBehind ? .vetro.subtracting(.elementDetection) : .vetro
        )
    }

    private func launch(_ screen: String, textSize: String = "UICTContentSizeCategoryL") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "--vetro-ui-test-screen", screen, "-UIPreferredContentSizeCategoryName", textSize
        ]
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        return app
    }
}
