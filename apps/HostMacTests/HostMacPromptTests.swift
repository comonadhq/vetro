import CoreProtocol
import Foundation
import Synchronization
import Testing
@testable import VetroHost

@Suite("The Mac names the prompts of macOS", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostMacPromptTests {
    @Test("The phone learns which prompt of macOS is open, one time for each change [control:host-mac-prompt]")
    func phoneLearnsOfThePrompt() async throws {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil
        )
        defer { Task { await harness.stop() } }
        let finder = PromptBox()
        harness.controller.macPromptFinder = finder
        _ = try await harness.awaitNextSurfaceOutcome()

        for prompt in [MacPrompt.password, .touchID, .question, nil] {
            finder.show(prompt)
            #expect(try await nextPrompt(harness) == prompt)
        }
        finder.show(.question)
        #expect(try await nextPrompt(harness) == .question)
        finder.show(.question)
        #expect(try await nextPrompt(harness) == .question)
        finder.show(.password)
        #expect(try await nextPrompt(harness) == .password)
        finder.show(.question)
        #expect(try await nextPrompt(harness) == nil)
        finder.show(.password)
        #expect(try await nextPrompt(harness) == .password)
        harness.powerPort.setScreenLocked(true)
        #expect(try await nextPrompt(harness) == nil)
        #expect(harness.injector.count() == 0)
    }

    private func nextPrompt(_ harness: BiometricUnlockTestHarness) async throws -> MacPrompt? {
        try await harness.awaitMessage { message -> MacPrompt?? in
            if case let .macPrompt(prompt) = message { .some(prompt) } else { nil }
        }
    }

    @Test(
        "Only a visible window of macOS itself is a prompt [control:mac-prompt-owner]",
        arguments: [
            ([system("Frameworks/Security.framework/Versions/A/MachServices/SecurityAgent.bundle")], .password),
            ([system("Frameworks/LocalAuthentication.framework/Support/coreautha.bundle")], .touchID),
            ([system("CoreServices/UserNotificationCenter.app")], .question),
            ([system("CoreServices/AuthorizationPromptService.app")], .permission),
            ([system("A/UserNotificationCenter.app"), system("A/AuthorizationPromptService.app")], .permission),
            ([system("Resources/universalAccessAuthWarn.app")], .question),
            ([system("CoreServices/CoreLocationAgent.app")], .question),
            ([system("CoreServices/CoreServicesUIAgent.app")], .question),
            ([system("CoreServices/UserNotificationCenter.app"), system("A/SecurityAgent.bundle")], .password),
            ([system("A/SecurityAgent.bundle", alpha: 0)], nil),
            ([system("CoreServices/UserNotificationCenter.app", side: 4)], nil),
            ([window("/Applications/SecurityAgent.bundle/Contents/MacOS/A")], nil),
            ([system("../../Users/a/SecurityAgent.bundle")], nil),
            ([system("CoreServices/Finder.app")], nil),
            ([], nil)
        ] as [([ShownWindow], MacPrompt?)]
    )
    func onlyMacOSOwnsAPrompt(windows: [ShownWindow], prompt: MacPrompt?) {
        #expect(SystemMacPromptFinder.openPrompt(among: windows) { _ in true }?.prompt == prompt)
        #expect(SystemMacPromptFinder.openPrompt(among: windows) { _ in false } == nil)
    }

    @Test("Only a program of Apple counts, by its signature [control:mac-prompt-signature]")
    func onlyAProgramOfAppleCounts() throws {
        let program = Process()
        program.executableURL = URL(filePath: "/bin/sleep")
        program.arguments = ["30"]
        try program.run()
        defer { program.terminate() }

        #expect(AppleProgram.isSigned(program.processIdentifier))
        #expect(!AppleProgram.isSigned(getpid()))
        #expect(!AppleProgram.isSigned(-1))
    }

    @Test("Questions that come again and again give 3 messages in a minute at most [control:mac-prompt-limit]")
    func repeatedQuestionsHaveALimit() {
        var news = MacPromptNews()
        let start = ContinuousClock.now
        func question(_ window: Int) -> OpenMacPrompt {
            OpenMacPrompt(prompt: .question, window: window)
        }
        for window in 1 ... 3 {
            #expect(news.take(question(window), at: start) == question(window))
            #expect(news.take(question(window), at: start + .seconds(1)) == question(window))
        }
        #expect(news.take(question(4), at: start + .seconds(59)) == question(3))
        #expect(news.take(OpenMacPrompt(prompt: .password, window: 5), at: start + .seconds(59))?.prompt == .password)
        #expect(news.take(nil, at: start + .seconds(59)) == nil)
        #expect(news.take(question(4), at: start + .seconds(60)) == question(4))
    }

    @Test("A question that stays open keeps its message while others come and go [control:mac-prompt-limit-below]")
    func openQuestionKeepsItsMessage() {
        let start = ContinuousClock.now
        let below = OpenMacPrompt(prompt: .question, window: 1)
        for first in [below, nil] {
            var news = MacPromptNews()
            var shown = news.take(first, at: start)
            var messages = shown == nil ? 0 : 1
            for second in 1 ..< 60 {
                let next = second.isMultiple(of: 2) ? first : OpenMacPrompt(prompt: .question, window: second)
                let now = news.take(next, at: start + .seconds(second))
                #expect(first == nil || now != nil, "\(second)")
                messages += now == nil || now == shown ? 0 : 1
                shown = now
            }
            #expect(messages == MacPromptNews.mostQuestions)
        }
        var news = MacPromptNews()
        for window in 1 ... 3 {
            _ = news.take(OpenMacPrompt(prompt: .question, window: window), at: start)
        }
        let password = OpenMacPrompt(prompt: .password, window: 9)
        #expect(news.take(password, at: start) == password)
        #expect(news.take(below, at: start) == nil)
    }

    @Test("Vetro presses no button of a prompt that it names [control:mac-prompt-protected]")
    func namedPromptsAreProtected() {
        #expect(SystemMacPromptFinder.identifiers.isSubset(of: ProtectedApps.ownAnswers))
    }

    @Test("UserNotificationCenter alerts remain banner-only and cannot create remote dialog approvals")
    func userNotificationCenterCannotCreateRemoteDialogApproval() throws {
        let open = try #require(SystemMacPromptFinder.openPrompt(
            among: [Self.system("CoreServices/UserNotificationCenter.app")]
        ) { _ in true })
        #expect(open.prompt == .question)
        #expect(!open.supportsRemoteDialogAction)
        let approval = SystemMacPromptInspector.buildApproval(
            open: open,
            texts: ["Forged Local Alert", "Click Allow to proceed."],
            buttons: [
                PromptButtonCandidate(title: "Cancel", frame: nil, isDefault: false, isCancel: true),
                PromptButtonCandidate(title: "Allow", frame: nil, isDefault: true, isCancel: false)
            ]
        )
        #expect(approval == nil)
    }

    nonisolated static func system(_ bundle: String, alpha: Double = 1, side: CGFloat = 300) -> ShownWindow {
        window("/System/Library/\(bundle)/Contents/MacOS/Program", alpha: alpha, side: side)
    }

    nonisolated static func window(_ program: String, alpha: Double = 1, side: CGFloat = 300) -> ShownWindow {
        ShownWindow(number: 7, owner: 1, program: program, alpha: alpha, size: CGSize(width: side, height: side))
    }
}

private final class PromptBox: MacPromptFinding {
    private let state = Mutex((window: 0, prompt: MacPrompt?.none))

    func show(_ prompt: MacPrompt?) {
        state.withLock { $0 = ($0.window + 1, prompt) }
    }

    func openPrompt() -> OpenMacPrompt? {
        state.withLock { state in state.prompt.map { OpenMacPrompt(prompt: $0, window: state.window) } }
    }
}
