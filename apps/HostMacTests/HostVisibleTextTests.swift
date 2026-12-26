import Testing

@Suite("Recognized text of the Host tests")
struct HostVisibleTextTests {
    @Test("A long text permits a wrong letter, and a short one does not", arguments: [
        ("A phone cannot connect. Finish the setup.", "A phone eannot eonnect. Finish the setup. Set Up", true),
        ("Start sharing again.", "Failed. Start sharing a gain. Your Tailnet", true),
        ("A phone cannot connect. Finish the setup.", "A phone can connect. Sharing is on.", false),
        ("Sharing is on", "Studio Mac Sharing is off. Start Sharing", false),
        ("Confirm", "Set Up Vetro for Mac", false)
    ])
    func wrongLetters(expected: String, recognized: String, isShown: Bool) {
        #expect(shows(expected, in: recognized) == isShown)
    }

    @Test("The beginning of a text counts only at its place", arguments: [
        ("A phone cannot connect", "A phone eannot connect, because sharing AS off. Start Sharing", true),
        ("A phone cannot connect", "Start Sharing A phone cannot connect, because sharing is off.", false),
        ("A phone cannot connect", "A phoThe eannot eonnect, because sharing is off.", false)
    ])
    func beginnings(expected: String, recognized: String, isFirst: Bool) {
        #expect(begins(with: expected, in: recognized) == isFirst)
    }

    @Test("A text that nobody named is an error, also when it is there")
    func unnamedText() {
        let text = VisibleText(description: "Start Sharing", expected: ["Start"])
        #expect(text.contains("Start"))
        withKnownIssue { _ = text.contains("Sharing") }
    }
}
