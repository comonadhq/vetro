import XCTest

@MainActor
final class AnswerPanelUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testApproveAndDenySendTheAnswer() throws {
        try requirePhone()
        let denied = XCUIApplication.showing("approval-strip", ["--vetro-ui-test-approves"])
        denied.tap("approval.review")
        let deny = denied.buttons["approval.deny"]
        XCTAssertTrue(deny.takesTaps())
        XCTAssertEqual(deny.label, "Deny")
        XCTAssertTrue(denied.buttons["approval.approve"].isHittable)
        XCTAssertTrue(denied.descendants(matching: .any)["approval.time"].exists)
        XCTAssertTrue(deny.taps { denied.staticTexts["Denied"].exists }, "Deny sent no answer")

        let approved = XCUIApplication.showing("approval-command", ["--vetro-ui-test-approves"])
        XCTAssertTrue(approved.descendants(matching: .any)["Command to run"].appears())
        let approve = approved.buttons["approval.approve"]
        XCTAssertTrue(approve.taps { approved.text(containing: "Answer sent.").exists }, "Approve sent no answer")
        XCTAssertFalse(approved.buttons["approval.deny"].exists)
    }

    // [control:approval-panel-race]
    func testAPanelThatStillOpensGivesWay() throws {
        try requirePhone()
        let app = XCUIApplication.showing(FullRun.isOn ? "approval-brief" : "approval-locked", isStill: false)
        let wasOpening = app.otherElements["approval.wasOpening"]
        let panel = app.descendants(matching: .any)["approval.panel"]
        if FullRun.isOn {
            XCTAssertTrue(wasOpening.appears(), "a question that ends")
            XCTAssertTrue(panel.disappears())
            XCTAssertTrue(app.buttons["workspace.toolButton"].takesTaps())

            try app.go(to: "approval-over-page")
            XCTAssertTrue(wasOpening.appears(), "a page below a question")
            XCTAssertTrue(app.buttons["approval.deny"].takesTaps())

            try app.go(to: "approval-locked")
        }
        XCTAssertTrue(wasOpening.appears(), "a question below App Lock")
        XCTAssertTrue(app.buttons["Unlock with Face ID"].takesTaps())
        XCTAssertTrue(panel.disappears())
        XCTAssertFalse(app.buttons["approval.deny"].exists)
        XCTAssertFalse(app.buttons["approval.approve"].exists)
    }

    // [control:history-opens-details]
    func testNotificationsOpenTheQuestionAndTheDetailsOfAMac() throws {
        try requireFullRun()
        try requirePhone()
        let waiting = XCUIApplication.showing("approval-in-mac-panel")
        waiting.tap("notifications.open")
        let history = waiting.navigationBars["Notifications"]
        XCTAssertTrue(history.appears())
        let reviews = waiting.buttons.matching(identifier: "approval.review")
        XCTAssertTrue(reviews.firstMatch.appears())
        let tappable = reviews.allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertEqual(tappable.count, 1)
        let review = try XCTUnwrap(tappable.first)
        XCTAssertEqual(review.label, "Review")
        XCTAssertGreaterThanOrEqual(review.frame.height, 43.99)
        review.tap()
        XCTAssertTrue(history.disappears())
        XCTAssertTrue(waiting.buttons["approval.deny"].takesTaps())
        XCTAssertTrue(waiting.descendants(matching: .any)["approval.time"].exists)
        XCTAssertFalse(waiting.buttons["approval.approve"].exists)
        XCTAssertFalse(waiting.buttons["approval.done"].exists)

        let app = XCUIApplication.showing("workspace-mac-panel", ["--vetro-ui-test-notifications"])
        let bell = app.buttons["notifications.open"]
        XCTAssertTrue(bell.hasValue("Unread"))
        bell.tap()
        let row = app.buttons.matching(identifier: "notifications.row").firstMatch
        XCTAssertTrue(row.takesTaps())
        XCTAssertTrue(row.label.contains("Studio Mac"), row.label)
        row.tap()
        XCTAssertTrue(app.staticTexts["Ways to Studio Mac"].appears())
        XCTAssertFalse(app.navigationBars["Notifications"].exists)
        XCTAssertFalse(app.scrollViews["workspace.macPanel"].exists)

        app.tap("Close")
        app.useVetroControls("workspace.tool.mac")
        app.tap("notifications.open")
        app.tap("notifications.clear")
        let isConfirm = NSPredicate(format: "label == 'Clear History' AND identifier != 'notifications.clear'")
        let confirm = app.buttons.matching(isConfirm).firstMatch
        XCTAssertTrue(confirm.takesTaps())
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Nothing yet"].appears())
    }
}
