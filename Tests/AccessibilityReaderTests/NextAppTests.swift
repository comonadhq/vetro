import AccessibilityReader
import Testing

@Suite("The app that comes to the front when a person leaves a password field")
struct NextAppTests {
    private static let safari = SwitchableApp(processID: 1, bundleID: "com.apple.Safari", hasWindow: true)
    private static let notes = SwitchableApp(processID: 2, bundleID: "com.apple.Notes", hasWindow: true)
    private static let mail = SwitchableApp(processID: 3, bundleID: "com.apple.mail", hasWindow: true)
    private static let finder = SwitchableApp(processID: 4, bundleID: NextApp.finder, hasWindow: false)
    private static let openFinder = SwitchableApp(processID: 4, bundleID: NextApp.finder, hasWindow: true)

    private static func protected(_ bundleID: String) -> SwitchableApp {
        SwitchableApp(processID: 9, bundleID: bundleID, hasWindow: true)
    }

    @Test(
        "The next normal app comes, and the Finder when no other app has a window [control:leave-next-app]",
        arguments: [
            ([safari, notes, mail, finder], notes),
            ([safari, openFinder, notes], openFinder),
            ([safari, finder], finder),
            ([safari], nil),
            ([], nil)
        ] as [([SwitchableApp], SwitchableApp?)]
    )
    func nextNormalAppComes(apps: [SwitchableApp], next: SwitchableApp?) {
        #expect(NextApp.choice(after: 1, among: apps) == next)
    }

    @Test(
        "An app that can hold a password field of its own never comes to the front [control:leave-no-protected-app]",
        arguments: [
            "com.1password.1password", "com.apple.Terminal", "com.apple.Passwords", "com.apple.loginwindow",
            "com.apple.systempreferences", "com.apple.ScreenContinuity", "uk.co.comonad.vetro.host"
        ]
    )
    func protectedAppStaysBehind(bundleID: String) {
        #expect(NextApp.choice(after: 1, among: [Self.safari, Self.protected(bundleID), Self.notes]) == Self.notes)
        #expect(NextApp.choice(after: 1, among: [Self.safari, Self.protected(bundleID)]) == nil)
    }
}
