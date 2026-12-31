import XCTest

@MainActor
final class AskVoiceUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // [control:voice-real-touches]
    func testATapKeepsTheWordsAndAHoldSendsThem() {
        let app = XCUIApplication()
        app.launchArguments = ["--vetro-ui-test-screen", "ask-compose"]
        app.launch()
        let microphone = app.buttons["voice.microphone"]
        XCTAssertTrue(microphone.waitForExistence(timeout: 10))
        XCTAssertEqual(microphone.label, "Speak")
        microphone.tap()
        expect("label == 'Done'", of: microphone)
        microphone.tap()
        expect("label == 'Speak'", of: microphone)
        let field = app.descendants(matching: .any)["ask.draft"].firstMatch
        expect("value == 'Show next month then search for lunch'", of: field)
        XCTAssertFalse(app.staticTexts["fixture.asked"].exists)

        microphone.press(forDuration: 1.5)
        let asked = app.staticTexts["fixture.asked"]
        XCTAssertTrue(asked.waitForExistence(timeout: 5))
        XCTAssertTrue(asked.label.hasSuffix("then search for lunch"), asked.label)
    }

    private func expect(_ format: String, of element: XCUIElement) {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: format), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 5), .completed, "\(format): \(element.label)")
    }
}
