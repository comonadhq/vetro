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
    func testAPersonWithNoMacTriesTheSampleAndComesBackToTheSetup() throws {
        try requirePhone()
        let app = XCUIApplication.showing("lobby-empty")
        app.tap("lobby.trySampleMac")
        let badge = app.buttons["workspace.mode.sample"]
        XCTAssertTrue(badge.appears())
        let step = app.staticTexts["workspace.guideCard.text"]
        XCTAssertTrue(step.hasValue("1 of 5"))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        let trackpad = app.otherElements["workspace.trackpadSurface"]
        XCTAssertTrue(
            holds {
                slide(on: trackpad)
                return step.value as? String == "2 of 5"
            },
            "a slide on the trackpad did not move the pointer"
        )

        app.useVetroControls("workspace.tool.mac")
        app.tap("sample.setUpMac")
        XCTAssertTrue(app.staticTexts["That was a sample. Now connect your own Mac."].appears())
        XCTAssertFalse(badge.exists)

        app.tap("lobby.trySampleMac")
        XCTAssertTrue(badge.taps { app.buttons["lobby.scanButton"].exists })
    }

    // [control:sample-badge-stays]
    func testTheBadgeStaysInReachInEachDirectionAtTheLargestText() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("sample-mac", textSize: .largest)
        let badge = app.buttons["workspace.mode.sample"]
        let window = app.windows.firstMatch
        XCTAssertTrue(badge.appears())
        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            let hasTurned = holds {
                (app.frame.width > app.frame.height) == orientation.isLandscape && window.frame == app.frame
            }
            XCTAssertTrue(hasTurned, "\(window.frame)")
            XCTAssertTrue(holds { window.frame.contains(badge.frame) }, "\(badge.frame)")
            XCTAssertTrue(badge.takesTaps(), "\(orientation.rawValue)")
            XCTAssertFalse(badge.frame.intersects(app.buttons["workspace.toolButton"].frame))
        }
    }

    private func slide(on trackpad: XCUIElement) {
        trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(
            forDuration: 0.05,
            thenDragTo: trackpad.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)),
            withVelocity: 400,
            thenHoldForDuration: 0
        )
    }
}
