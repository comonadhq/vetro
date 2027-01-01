import XCTest

// [control:answer-voice-audit]
@MainActor
final class AnswerVoiceOverUITests: XCTestCase {
    private static let minTargetPoints = 43.99
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testRequestsNameEachAnswer() throws {
        launch()
        try check("approval-strip", buttons: ["approval.review": "Review"], hasTools: true)
        try check("approval-panel", buttons: ["approval.approve": nil, "approval.deny": "Deny"])
        let time = app.descendants(matching: .any)["approval.time"]
        XCTAssertEqual(time.label, "Time left")
        XCTAssertEqual((time.value as? String)?.contains("minute"), true)
        try check("approval-command", buttons: ["approval.approve": nil, "approval.deny": "Deny"])
        XCTAssertTrue(app.descendants(matching: .any)["Command to run"].exists)
        try check("approval-ended", buttons: ["approval.done": nil])
        try check("workspace-blocked", buttons: ["workspace.leaveField": "Leave the Field"], hasTools: true)
        let banner = app.descendants(matching: .any)["workspace.inputBlockBanner"]
        XCTAssertEqual(banner.label, "A password field is open on the Mac.")
        XCTAssertEqual(
            banner.value as? String,
            "Typing and paste are paused. Finish on the Mac or click outside the field there."
        )
        XCTAssertTrue(app.buttons["workspace.leaveField"].isHittable)
    }

    // [control:consent-button-target]
    func testEachButtonThatLetsTheMacActHasItsTarget() throws {
        launch()
        let answers = ["approval.inlineAllow": nil, "approval.inlineDeny": "Don’t Allow", "approval.review": "Details"]
        try check("approval-mac-prompt", buttons: answers, hasTools: true)
        try check("workspace-password", buttons: ["workspace.passwordBarReturn": "Press Return"], hasTools: true)
        let fills = ["workspace.passwordBarMacPassword": nil, "workspace.passwordBarReturn": "Press Return"]
        try check("mac-prompt", buttons: fills, hasTools: true)
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        try check(
            "approval-unlock-failed",
            buttons: ["approval.review": "Review"].merging(isPhone ? ["workspace.macUnlockButton": nil] : [:]) { $1 },
            hasTools: true
        )
    }

    // [control:blocked-panel-audit]
    func testThePanelOfABlockedMacNamesTheStateAndTheStep() throws {
        launch()
        let isPhone = UIDevice.current.userInterfaceIdiom == .phone
        let titles = [
            "workspace-locked-ready": "Studio Mac is locked.",
            "workspace-locked-missed": isPhone ? "Studio Mac is still locked." : "Studio Mac is locked.",
            "workspace-view-only": "You can only watch.",
            "workspace-stopped": "Someone stopped sharing on the Mac.",
            "workspace-no-screen-access": "The Mac does not let Vetro see the screen."
        ]
        let unlock: [String: String?] = isPhone ? ["workspace.macUnlockButton": nil] : [:]
        let steps: [String: [String: String?]] = [
            "workspace-locked-ready": unlock,
            "workspace-locked-missed": unlock,
            "workspace-view-only": ["workspace.zoomButton": "Zoom"],
            "workspace-stopped": ["workspace.blockedPanel.chooseDisplay": "Choose a Display"]
        ]
        for (screen, title) in titles.sorted(by: { $0.key < $1.key }) {
            let end: [String: String?] = ["workspace.blockedPanel.endSession": "End Session"]
            try check(screen, buttons: end.merging(steps[screen] ?? [:]) { $1 }, hasTools: true)
            XCTAssertEqual(app.descendants(matching: .any)["workspace.blockedPanel.title"].label, title)
            XCTAssertFalse(app.otherElements["workspace.trackpadSurface"].exists, screen)
        }

        try check("workspace-fan-blocked", hasTools: true, types: .vetro.subtracting(.elementDetection))
        let reason = app.descendants(matching: .any)["workspace.blockedReason"]
        XCTAssertTrue(reason.label.hasPrefix("The Mac is locked."), reason.label)
    }

    func testFollowedWindowNamesEachButton() throws {
        launch()
        try check("job-running", hasTools: true)
        XCTAssertTrue(app.buttons["Stop Following"].exists)
        try check("job-asks", buttons: ["job.review": "Review"], hasTools: true)
        try check("job-question", buttons: ["job.button.0": "Replace", "job.button.1": "Keep Both"])
        try check("job-open-only", buttons: ["job.open": nil])
        try check("job-done", hasTools: true)
    }

    func testAskNamesEachPlace() throws {
        launch()
        try check("ask-looking", buttons: ["ask.stop": nil], hasTools: true)
        try check("ask-choose", buttons: ["ask.choice.0": nil, "ask.choice.1": nil])
        XCTAssertTrue(app.buttons["ask.choice.0"].label.hasPrefix("1, Book the train, "))
        XCTAssertTrue(app.buttons["ask.choice.1"].label.hasPrefix("2, Rent two bikes, "))
        try check("ask-step", buttons: ["approval.approve": nil, "approval.deny": "Not This"])
        try check("ask-finger", buttons: ["ask.stop": nil], hasTools: true)
        try check("ask-ended", buttons: ["ask.stop": nil], hasTools: true)
        try check("ask-text-too-long", buttons: ["ask.next": "Show the Step"])
        let reason = app.staticTexts["This text is too long for one step. Send a shorter part."]
        XCTAssertTrue(reason.exists)
        let keyboardTop = systemKeyboardTop
        XCTAssertLessThan(reason.frame.maxY, keyboardTop)
        XCTAssertLessThanOrEqual(app.descendants(matching: .any)["ask.text"].frame.maxY, keyboardTop)
    }

    private var systemKeyboardTop: CGFloat {
        [app.otherElements["SystemInputAssistantView"], app.keyboards.firstMatch]
            .filter(\.exists)
            .map(\.frame.minY)
            .min() ?? .infinity
    }

    private func launch() {
        app.launchArguments = [
            "--vetro-ui-test-screen", "approval-strip",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryL"
        ]
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.approval-strip"].waitForExistence(timeout: 20))
    }

    private func check(
        _ screen: String,
        buttons: [String: String?] = [:],
        hasTools: Bool = false,
        types: XCUIAccessibilityAuditType = .vetro
    ) throws {
        try app.open(XCTUnwrap(URL(string: "vetro://ui-test-screen/\(screen)")))
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
        for (identifier, label) in buttons {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "\(screen): \(identifier)")
            XCTAssertFalse(button.label.isEmpty, "\(screen): \(identifier)")
            if let label {
                XCTAssertEqual(button.label, label, screen)
            }
            let size = button.frame.size
            XCTAssertGreaterThanOrEqual(min(size.width, size.height), Self.minTargetPoints, "\(screen): \(identifier)")
        }
        let tools = app.buttons["workspace.toolButton"]
        XCTAssertEqual(tools.exists && tools.isHittable, hasTools, screen)
        try performStrictAudit(on: app, screen: screen, types: types, systemKeyboardTop: systemKeyboardTop.nextDown)
    }
}
