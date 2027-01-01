import XCTest

@MainActor
final class FirstRunUITests: XCTestCase {
    private static let screens = [
        "lobby-empty": "lobby.scanButton", "lobby-sent": "lobby.scanButton", "lobby-found": "lobby.foundMac",
        "lobby-network-off": "settings.open", "lobby-away": "lobby.mac", "lobby-asleep-no-wake": "lobby.mac",
        "lobby-pair-again": "lobby.mac", "lobby-tailscale-off": "lobby.mac", "away-access": "Close",
        "tailnet-sign-in": "Close", "pair-mac-camera-off": "Enter Details Instead", "pair-mac-digits": "Close",
        "pair-mac-manual": "pairing.values", "upgrade-after-pairing": "upgrade.buy",
        "workspace-connecting-slow": "connecting.stop", "sample-mac": "workspace.mode.sample",
        "sample-notice": "Dismiss", "lobby-after-sample": "lobby.trySampleMac"
    ]

    override func setUp() async throws {
        continueAfterFailure = false
    }

    // [control:first-run-network-after-tap]
    func testTheFirstTapOpensTheCodePage() throws {
        try requirePhone()
        let app = XCUIApplication.showing("lobby-empty")
        let question = app.staticTexts["localNetwork.question"]
        XCTAssertFalse(question.appears(within: 0.5), "iOS asked before the first tap")
        app.tap("lobby.scanButton")
        XCTAssertTrue(app.staticTexts["Pair Mac"].appears())
        XCTAssertTrue(question.appears())
        app.tap("Enter Details Instead")
        XCTAssertTrue(app.staticTexts["Enter Details"].appears())
        XCTAssertTrue(app.buttons["pairing.values"].exists)
        app.tap("Close")
        XCTAssertTrue(app.buttons["lobby.scanButton"].takesTaps())
    }

    // [control:first-run-voiceover] [control:sample-voiceover]
    func testTheFirstRunPassesTheAudit() throws {
        try requireFullRun()
        try requirePhone()
        continueAfterFailure = true
        let app = XCUIApplication.showing("lobby-empty")
        for (screen, button) in Self.screens.sorted(by: { $0.key < $1.key }) {
            try audit(screen, in: app, buttons: [button: nil])
        }
        try app.go(to: "lobby-found")
        app.tap("Set Up Another Mac")
        XCTAssertTrue(app.buttons["lobby.sendToMac"].appears())
        XCTAssertTrue(app.buttons["lobby.foundMac"].exists)
        app.tap("lobby.sendToMac")
        XCTAssertTrue(app.otherElements["ActivityListView"].appears())

        let page = XCUIApplication.showing("sample-own-mac", ["--vetro-ui-test-black-picture"])
        XCTAssertTrue(page.text(containing: "Commands, Finds and runs a menu command of the Mac app.").appears())
        try performStrictAudit(on: page, screen: "sample-own-mac")
    }

    // [control:first-run-large-text] [control:held-show-macs]
    func testTheOneButtonStaysInReachAtTheLargestText() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("lobby-empty", textSize: .largest)
        for (screen, button) in [
            ("lobby-empty", "lobby.scanButton"), ("lobby-network-off", "settings.open"),
            ("upgrade-after-pairing", "upgrade.buy"), ("lend-microphone-words", "microphone.button")
        ] {
            try app.go(to: screen)
            XCTAssertTrue(app.buttons[button].scrollsIntoReach(in: app), "\(button) on \(screen)")
        }
        let words = app.staticTexts["microphone.words"]
        XCTAssertTrue(words.appears())
        XCTAssertLessThanOrEqual(words.frame.maxY, app.buttons["microphone.button"].frame.minY)

        try app.go(to: "lobby-waiting")
        let status = app.descendants(matching: .any).matching(identifier: "lobby.reconnection")
        XCTAssertTrue(status.firstMatch.hasLabel("This device has no network."))
        XCTAssertEqual(status.count, 1)
        let cancel = app.buttons.matching(identifier: "lobby.reconnection.cancel")
        XCTAssertEqual(cancel.count, 1)
        XCTAssertTrue(cancel.firstMatch.isHittable)
        XCTAssertGreaterThanOrEqual(cancel.firstMatch.frame.height, 44)
        XCTAssertFalse(app.buttons["lobby.connect"].exists)
        cancel.firstMatch.tap()
        XCTAssertTrue(status.firstMatch.disappears())

        try app.go(to: "workspace-held")
        let macs = app.buttons["workspace.showMacs"]
        XCTAssertTrue(macs.scrollsIntoReach(in: app))
        macs.tap()
        XCTAssertTrue(status.firstMatch.appears())
    }
}
