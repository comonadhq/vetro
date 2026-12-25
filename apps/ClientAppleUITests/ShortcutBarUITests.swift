import XCTest

@MainActor
final class ShortcutBarUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:shortcut-recorder-saves]
    func testARecordedShortcutBecomesTheFirstKeyOfTheBar() {
        let app = launch()
        app.buttons["shortcutEditor.new"].tap()
        let save = app.buttons["shortcutRecorder.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled)
        app.buttons["shortcutRecorder.key.modifier-8-left"].tap()
        XCTAssertFalse(save.isEnabled)
        app.buttons["shortcutRecorder.key.k"].tap()
        XCTAssertTrue(save.isEnabled)
        let name = app.textFields["shortcutRecorder.name"]
        name.tap()
        name.typeText("Jump\n")
        save.tap()

        let first = keys(in: app).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertEqual(first.label, "Jump Command K")
        app.buttons["Close"].tap()
        let key = app.buttons["workspace.ownShortcut"]
        XCTAssertTrue(key.waitForExistence(timeout: 10))
        XCTAssertEqual(key.label, "Jump Command K")
    }

    // [control:shortcut-editor-spoken]
    func testTheEditorNamesEachKeyAndRemovesAndMovesIt() {
        let app = launch()
        let first = keys(in: app).element(boundBy: 0)
        XCTAssertEqual(first.label, "Address Command L")
        let remove = app.buttons.matching(NSPredicate(format: "label == %@", "Remove Key")).firstMatch
        XCTAssertEqual(remove.value as? String, "Address Command L")
        remove.tap()
        let next = NSPredicate(format: "label == %@", "New Tab Command T")
        XCTAssertEqual(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: next, object: first)], timeout: 10),
            .completed
        )
        let toAdd = app.buttons["Address Command L"]
        for _ in 0 ..< 6 where !toAdd.exists {
            app.swipeUp()
        }
        XCTAssertTrue(toAdd.waitForExistence(timeout: 10))
        for _ in 0 ..< 6 where !first.isHittable {
            app.swipeDown()
        }
        let moved = keys(in: app).element(boundBy: 0).label
        first.press(
            forDuration: 1,
            thenDragTo: keys(in: app).element(boundBy: 2),
            withVelocity: .slow,
            thenHoldForDuration: 1
        )
        let isMoved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", moved), object: first)
        XCTAssertEqual(XCTWaiter().wait(for: [isMoved], timeout: 10), .completed)
    }

    private func keys(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "shortcutEditor.key")
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "workspace-shortcut-editor"]
        app.launch()
        XCTAssertTrue(app.buttons["shortcutEditor.new"].waitForExistence(timeout: 20))
        return app
    }
}
