import Synchronization
import Testing
@testable import InputEngine

@Suite("Accessibility for Each App")
struct AccessibilityPerAppTests {
    @Test("macOS before 27.3 gets no new question [control:access-earlier-macos]")
    func earlierMacOSGetsNoNewQuestion() {
        let mac = FakePermissionList(chosenApps: [])
        let checker = SystemAccessibilityPermissionChecker(systemConstant: { _ in nil }, isTrusted: mac.answer)

        #expect(!checker.asksPerApp)
        #expect(checker.canControl(.everyApp))
        #expect(checker.canControl(.app(bundleID: "com.example.editor")))
        #expect(mac.questions.isEmpty)
        checker.requestAccessibility()
        #expect(mac.questions == [["AXTrustedCheckOptionPrompt": "true"]])
    }

    @Test(
        "macOS 27.3 answers for all apps and for one app, and only a request can prompt [control:access-per-app-check]"
    )
    func eachAppHasItsAnswer() {
        let mac = FakePermissionList(chosenApps: ["com.example.editor"])
        let constants = [
            "kAXTrustedCheckOptionTargetBundleIdentifier": "target",
            "kAXTrustedCheckTargetAllApplications": "every app"
        ]
        let checker = SystemAccessibilityPermissionChecker(systemConstant: { constants[$0] }, isTrusted: mac.answer)

        #expect(checker.asksPerApp)
        #expect(!checker.canControl(.everyApp))
        #expect(checker.canControl(.app(bundleID: "com.example.editor")))
        #expect(!checker.canControl(.app(bundleID: "com.example.browser")))
        checker.requestAccessibility()
        #expect(mac.questions == [
            ["target": "every app"],
            ["target": "com.example.editor"],
            ["target": "com.example.browser"],
            ["target": "every app", "AXTrustedCheckOptionPrompt": "true"]
        ])
    }
}

private final class FakePermissionList: Sendable {
    private let chosenApps: Set<String>
    private let asked = Mutex<[[String: String]]>([])

    init(chosenApps: Set<String>) {
        self.chosenApps = chosenApps
    }

    var questions: [[String: String]] {
        asked.withLock { $0 }
    }

    func answer(_ options: [String: Any]) -> Bool {
        asked.withLock { $0.append(options.mapValues { "\($0)" }) }
        return (options["target"] as? String).map(chosenApps.contains) ?? false
    }
}
