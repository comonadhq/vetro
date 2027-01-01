import XCTest

// [control:answer-voice-audit]
@MainActor
final class AnswerVoiceOverUITests: XCTestCase {
    private struct Panel {
        let screen: String
        let title: String
        var buttons: [String: String?] = [:]
    }

    private static let minTargetPoints = 43.99
    private static let unlock: [String: String?] = ["workspace.macUnlockButton": nil]
    private static let panels = [
        Panel(screen: "workspace-locked-ready", title: "Studio Mac is locked.", buttons: unlock),
        Panel(screen: "workspace-locked-missed", title: "Studio Mac is still locked.", buttons: unlock),
        Panel(
            screen: "workspace-view-only",
            title: "You can only watch.",
            buttons: ["workspace.zoomButton": "Zoom"]
        ),
        Panel(
            screen: "workspace-stopped",
            title: "Someone stopped sharing on the Mac.",
            buttons: ["workspace.blockedPanel.chooseDisplay": "Choose a Display"]
        ),
        Panel(screen: "workspace-no-screen-access", title: "The Mac doesn’t let Vetro see the screen.")
    ]

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    // [control:consent-button-target]
    func testEachButtonThatLetsTheMacActHasItsNameAndItsTarget() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("approval-strip")
        try check("approval-strip", in: app, buttons: ["approval.review": "Review"], hasTools: true)
        try check("approval-panel", in: app, buttons: ["approval.approve": nil, "approval.deny": "Deny"])
        let time = app.descendants(matching: .any)["approval.time"]
        XCTAssertEqual(time.label, "Time left")
        XCTAssertEqual((time.value as? String)?.contains("minute"), true)
        try check("approval-command", in: app, buttons: ["approval.approve": nil, "approval.deny": "Deny"])
        XCTAssertTrue(app.descendants(matching: .any)["Command to run"].exists)
        try check("approval-ended", in: app, buttons: ["approval.done": nil])
        try check("workspace-blocked", in: app, buttons: ["workspace.leaveField": "Leave the Field"], hasTools: true)
        let banner = app.descendants(matching: .any)["workspace.inputBlockBanner"]
        XCTAssertEqual(banner.label, "A password field is open on the Mac.")
        XCTAssertEqual(
            banner.value as? String,
            "Typing and paste are paused. Finish on the Mac or click outside the field there."
        )
        XCTAssertTrue(app.buttons["workspace.leaveField"].isHittable)

        let answers = ["approval.inlineAllow": nil, "approval.inlineDeny": "Don’t Allow", "approval.review": "Details"]
        try check("approval-mac-prompt", in: app, buttons: answers, hasTools: true)
        let enter = ["workspace.passwordBarReturn": "Press Return"]
        try check("workspace-password", in: app, buttons: enter, hasTools: true)
        let fills = ["workspace.passwordBarMacPassword": nil, "workspace.passwordBarReturn": "Press Return"]
        try check("mac-prompt", in: app, buttons: fills, hasTools: true)
        let review = Self.unlock.merging(["approval.review": "Review"]) { $1 }
        try check("approval-unlock-failed", in: app, buttons: review, hasTools: true)
    }

    // [control:blocked-panel-audit]
    func testThePanelOfABlockedMacNamesTheStateAndTheStep() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("workspace-locked-ready")
        for panel in Self.panels {
            let end: [String: String?] = ["workspace.blockedPanel.endSession": "End Session"]
            let screen = panel.screen
            try check(screen, in: app, buttons: end.merging(panel.buttons) { $1 }, hasTools: true)
            XCTAssertEqual(app.descendants(matching: .any)["workspace.blockedPanel.title"].label, panel.title)
            XCTAssertFalse(app.otherElements["workspace.trackpadSurface"].exists, screen)
        }
        try check("workspace-fan-blocked", in: app, hasTools: true, types: .vetro.subtracting(.elementDetection))
        let reason = app.descendants(matching: .any)["workspace.blockedReason"]
        XCTAssertTrue(reason.label.hasPrefix("The Mac is locked."), reason.label)
    }

    func testAskAndAFollowedWindowNameEachPlace() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("job-running")
        try check("job-running", in: app, hasTools: true)
        XCTAssertTrue(app.buttons["Stop Following"].exists)
        try check("job-asks", in: app, buttons: ["job.review": "Review"], hasTools: true)
        try check("job-question", in: app, buttons: ["job.button.0": "Replace", "job.button.1": "Keep Both"])
        try check("job-open-only", in: app, buttons: ["job.open": nil])

        try check("ask-looking", in: app, buttons: ["ask.stop": nil], hasTools: true)
        try check("ask-choose", in: app, buttons: ["ask.choice.0": nil, "ask.choice.1": nil])
        XCTAssertTrue(app.buttons["ask.choice.0"].label.hasPrefix("1, Book the train, "))
        XCTAssertTrue(app.buttons["ask.choice.1"].label.hasPrefix("2, Rent two bikes, "))
        try check("ask-step", in: app, buttons: ["approval.approve": nil, "approval.deny": "Not This"])
        try check("ask-finger", in: app, buttons: ["ask.stop": nil], hasTools: true)
        try check("ask-text-too-long", in: app, buttons: ["ask.next": "Show the Step"])
        let reason = app.staticTexts["This text is too long for one step. Send a shorter part."]
        XCTAssertTrue(reason.exists)
        XCTAssertLessThan(reason.frame.maxY, app.systemKeyboardTop)
        XCTAssertLessThanOrEqual(app.descendants(matching: .any)["ask.text"].frame.maxY, app.systemKeyboardTop)
    }

    private func check(
        _ screen: String,
        in app: XCUIApplication,
        buttons: [String: String?] = [:],
        hasTools: Bool = false,
        types: XCUIAccessibilityAuditType = .vetro
    ) throws {
        try audit(screen, in: app, buttons: buttons, types: types)
        for identifier in buttons.keys {
            let size = app.buttons[identifier].firstMatch.frame.size
            XCTAssertGreaterThanOrEqual(min(size.width, size.height), Self.minTargetPoints, "\(screen): \(identifier)")
        }
        let tools = app.buttons["workspace.toolButton"]
        XCTAssertEqual(tools.exists && tools.isHittable, hasTools, screen)
    }
}
