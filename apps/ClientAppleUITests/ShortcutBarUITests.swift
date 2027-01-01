import XCTest

@MainActor
final class ShortcutBarUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:shortcut-editor-spoken] [control:shortcut-recorder-saves]
    func testAPersonRemovesAKeyAndRecordsTheFirstKeyOfTheBar() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("workspace-shortcut-editor")
        let first = app.descendants(matching: .any).matching(identifier: "shortcutEditor.key").element(boundBy: 0)
        XCTAssertTrue(first.hasLabel("Address Command L"))
        let remove = app.buttons.matching(NSPredicate(format: "label == %@", "Remove Key")).firstMatch
        XCTAssertEqual(remove.value as? String, "Address Command L")
        remove.tap()
        XCTAssertTrue(first.hasLabel("New Tab Command T"))

        app.tap("shortcutEditor.new")
        let save = app.buttons["shortcutRecorder.save"]
        XCTAssertTrue(save.appears())
        XCTAssertFalse(save.isEnabled)
        app.buttons["shortcutRecorder.key.modifier-8-left"].tap()
        XCTAssertFalse(save.isEnabled)
        app.buttons["shortcutRecorder.key.k"].tap()
        XCTAssertTrue(holds { save.isEnabled })
        let name = app.textFields["shortcutRecorder.name"]
        name.tap()
        name.typeText("Jump\n")
        save.tap()
        XCTAssertTrue(first.hasLabel("Jump Command K"))
        app.tap("Close")
        XCTAssertTrue(app.buttons["workspace.ownShortcut"].hasLabel("Jump Command K"))
    }
}
