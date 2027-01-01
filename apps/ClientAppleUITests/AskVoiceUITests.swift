import XCTest

@MainActor
final class AskVoiceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testDoItAnswersTheStep() throws {
        try requirePhone()
        let app = XCUIApplication.showing("ask-step", ["--vetro-ui-test-approves"])
        let doIt = app.buttons["approval.approve"]
        XCTAssertTrue(doIt.hasLabel("Do It"))
        XCTAssertEqual(app.buttons["approval.deny"].label, "Not This")
        XCTAssertTrue(doIt.taps { app.text(containing: "Answer sent.").exists }, "Do It sent no answer")
    }

    // [control:voice-real-touches] [control:voice-file-button]
    func testATapKeepsTheWordsAndAHoldSendsThem() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("ask-compose")
        let microphone = app.buttons["voice.microphone"]
        XCTAssertTrue(microphone.hasLabel("Speak"))
        XCTAssertEqual(app.buttons.matching(identifier: "voice.microphone").count, 1)
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        microphone.tap()
        XCTAssertTrue(microphone.hasLabel("Done"))
        microphone.tap()
        XCTAssertTrue(microphone.hasLabel("Speak"))
        let draft = app.descendants(matching: .any)["ask.draft"].firstMatch
        XCTAssertTrue(draft.hasValue("Show next month then search for lunch"))
        let asked = app.staticTexts["fixture.asked"]
        XCTAssertFalse(asked.exists)

        microphone.press(forDuration: 1.5)
        XCTAssertTrue(asked.appears())
        XCTAssertTrue(asked.label.hasSuffix("then search for lunch"), asked.label)

        try app.go(to: "ask-compose-missing-file")
        let file = app.buttons["voice.file"]
        XCTAssertTrue(file.hasLabel("Download"))
        file.tap()
        XCTAssertTrue(file.hasLabel("Try Again"))
    }

    func testTheWordOfCommandsBecomesAnAskDraft() throws {
        try requireFullRun()
        try requirePhone()
        let app = XCUIApplication.showing("workspace-commands")
        let request = app.buttons["commands.ask"]
        XCTAssertTrue(request.takesTaps())
        XCTAssertLessThanOrEqual(request.frame.maxY, app.searchFields["commands.searchField"].frame.minY)
        XCTAssertTrue(app.buttons.matching(identifier: "commands.row").firstMatch.isHittable)
        request.tap()
        XCTAssertTrue(app.descendants(matching: .any)["ask.draft"].firstMatch.hasValue("sa"))
        let action = app.buttons["ask.start"]
        XCTAssertTrue(action.hasLabel("Find This on the Screen"))
        app.segmentedControls["ask.mode"].buttons["Show Me"].tap()
        XCTAssertTrue(action.hasLabel("Show Me"))
        XCTAssertFalse(app.buttons["approval.approve"].exists)
    }
}
