import XCTest

// [control:approval-panel-race]
@MainActor
final class AnswerPanelUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testAQuestionThatEndsWhileItOpensDoesNotStay() {
        show("approval-brief")
        XCTAssertTrue(app.descendants(matching: .any)["approval.panel"].waitForNonExistence(timeout: 10))
        waitUntilHittable(app.buttons["workspace.toolButton"])
    }

    func testAPageThatStillOpensDoesNotStayOverAQuestion() {
        show("approval-over-page")
        waitUntilHittable(app.buttons["approval.deny"])
    }

    func testAppLockCoversAQuestionThatStillOpens() {
        show("approval-locked")
        waitUntilHittable(app.buttons["Unlock with Face ID"])
        XCTAssertTrue(app.descendants(matching: .any)["approval.panel"].waitForNonExistence(timeout: 10))
        XCTAssertFalse(app.buttons["approval.deny"].exists)
        XCTAssertFalse(app.buttons["approval.approve"].exists)
    }

    func testReviewFromNotificationsOpensThePendingQuestionWithoutAnswering() throws {
        launch("approval-in-mac-panel")
        let bell = app.buttons["notifications.open"]
        waitUntilHittable(bell)
        bell.tap()
        let history = app.navigationBars["Notifications"]
        XCTAssertTrue(history.waitForExistence(timeout: 5))
        let reviews = app.buttons.matching(identifier: "approval.review")
        let tappable = reviews.allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertEqual(tappable.count, 1)
        let review = try XCTUnwrap(tappable.first)
        XCTAssertEqual(review.label, "Review")
        XCTAssertGreaterThanOrEqual(review.frame.height, 43.99)
        review.tap()
        XCTAssertTrue(history.waitForNonExistence(timeout: 5))
        waitUntilHittable(app.buttons["approval.deny"])
        XCTAssertTrue(app.descendants(matching: .any)["approval.time"].exists)
        XCTAssertFalse(app.buttons["approval.approve"].exists)
        XCTAssertFalse(app.buttons["approval.done"].exists)
    }

    // [control:history-opens-details]
    func testAFinishedRowOpensTheDetailsOfItsMacAndClosesThePanel() {
        launch("workspace-mac-panel", extraArguments: ["--vetro-ui-test-notifications"])
        let bell = app.buttons["notifications.open"]
        waitUntilHittable(bell)
        bell.tap()
        let row = app.buttons.matching(identifier: "notifications.row").firstMatch
        waitUntilHittable(row)
        XCTAssertTrue(row.label.contains("Studio Mac"), row.label)
        row.tap()
        XCTAssertTrue(app.staticTexts["Ways to Studio Mac"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Notifications"].exists)
        XCTAssertFalse(app.scrollViews["workspace.macPanel"].exists)
    }

    private func launch(_ screen: String, extraArguments: [String] = []) {
        app.launchArguments = ["--vetro-ui-test-screen", screen] + extraArguments
        app.launch()
        XCTAssertTrue(app.otherElements["vetro.screen.\(screen)"].waitForExistence(timeout: 20))
    }

    private func show(_ screen: String) {
        launch(screen)
        XCTAssertTrue(app.otherElements["approval.wasOpening"].waitForExistence(timeout: 10), screen)
    }

    private func waitUntilHittable(_ element: XCUIElement) {
        let isHittable = expectation(for: NSPredicate(format: "hittable == true"), evaluatedWith: element)
        wait(for: [isHittable], timeout: 10)
    }
}
