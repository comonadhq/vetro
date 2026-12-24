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
}
