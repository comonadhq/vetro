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
            expectedPasswordToUnlock: nil,
            waits: .short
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

    @Test("A question of macOS about Vetro itself gives the phone no answer to send [control:mac-prompt-own]")
    func questionAboutVetroStaysAtTheMac() throws {
        let buttons = [
            PromptButtonCandidate(title: "Don't Allow", frame: nil, isDefault: false, isCancel: true),
            PromptButtonCandidate(title: "Allow", frame: nil, isDefault: true, isCancel: false)
        ]
        let screen = try #require(SystemMacPromptFinder.openPrompt(
            among: [Self.system("CoreServices/UserNotificationCenter.app")]
        ) { _ in true })
        let permission = try #require(SystemMacPromptFinder.openPrompt(
            among: [Self.system("CoreServices/AuthorizationPromptService.app")]
        ) { _ in true })
        #expect(permission.supportsRemoteDialogAction)
        #expect(OwnNames.all.contains("Vetro for Mac"))
        for text in ["“Vetro for Mac” would like to access the microphone.", "VETROHOST asks for the screen."] {
            for open in [screen, permission] {
                #expect(SystemMacPromptInspector.buildApproval(open: open, texts: [text], buttons: buttons) == nil)
            }
        }
        let other = SystemMacPromptInspector.buildApproval(
            open: permission,
            texts: ["“Notes” would like to access your contacts."],
            buttons: buttons
        )
        #expect(other != nil)
    }

    @Test("Finder selects frontmost Z-order window across owners while keeping banner-only lower priority")
    func finderSelectsFrontmostZOrderWindow() {
        let front = ShownWindow(
            number: 10,
            owner: 41,
            program: "/System/Library/CoreServices/CoreLocationAgent.app/Contents/MacOS/Program",
            alpha: 1,
            size: CGSize(width: 300, height: 180)
        )
        let behind = ShownWindow(
            number: 99,
            owner: 42,
            program: "/System/Library/CoreServices/AuthorizationPromptService.app/Contents/MacOS/Program",
            alpha: 1,
            size: CGSize(width: 300, height: 180)
        )
        let found = SystemMacPromptFinder.openPrompt(among: [front, behind]) { _ in true }
        #expect(found?.window == 10 && found?.ownerPID == 41 && found?.prompt == .question)

        let banner = ShownWindow(
            number: 5,
            owner: 40,
            program: "/System/Library/CoreServices/UserNotificationCenter.app/Contents/MacOS/Program",
            alpha: 1,
            size: CGSize(width: 300, height: 180)
        )
        let beneathBanner = SystemMacPromptFinder.openPrompt(among: [banner, front, behind]) { _ in true }
        #expect(beneathBanner?.window == 10 && beneathBanner?.ownerPID == 41)
    }

    @Test("Inspector stops after successful AXPress, enforces window bounds, and blocks occluded points")
    func inspectorStopsAfterSuccessfulAXPressAndBlocksOccludedClicks() async throws {
        let open = OpenMacPrompt(
            prompt: .permission,
            window: 88,
            ownerPID: 55,
            frame: CGRect(x: 100, y: 100, width: 300, height: 180)
        )
        let clickCount = Mutex(0)
        let axPressCount = Mutex(0)
        let slowSnapshot = makeInspectorSnapshot(
            allowFrame: CGRect(x: 240, y: 220, width: 90, height: 30),
            onAllowPress: {
                axPressCount.withLock { $0 += 1 }
                return true
            }
        )
        let inspector = SystemMacPromptInspector(
            virtualMouse: nil,
            windowReader: { $0.window == 88 ? slowSnapshot : nil },
            coordinateClickGuard: { _, _ in true },
            cgClick: { _ in
                clickCount.withLock { $0 += 1 }
                return true
            },
            settleDuration: .zero
        )
        let inspected = try #require(inspector.inspect(open))
        #expect(await inspector.perform(.approved, on: inspected) { .open(open) } == .failed)
        #expect(axPressCount.withLock { $0 } == 1 && clickCount.withLock { $0 } == 0)

        let outsideSnapshot = makeInspectorSnapshot(
            allowFrame: CGRect(x: 900, y: 900, width: 90, height: 30),
            onAllowPress: { false }
        )
        let outsideInspector = SystemMacPromptInspector(
            virtualMouse: nil,
            windowReader: { $0.window == 88 ? outsideSnapshot : nil },
            coordinateClickGuard: { _, _ in true },
            cgClick: { _ in
                clickCount.withLock { $0 += 1 }
                return true
            },
            settleDuration: .zero
        )
        let outsideInspected = try #require(outsideInspector.inspect(open))
        #expect(await outsideInspector.perform(.approved, on: outsideInspected) { .open(open) } == .failed)
        #expect(clickCount.withLock { $0 } == 0)
    }

    @Test("Coordinate click occlusion guard blocks points covered by a higher-Z window")
    func coordinateClickOcclusionGuardBlocksHigherZCover() {
        let open = OpenMacPrompt(
            prompt: .permission,
            window: 88,
            ownerPID: 55,
            frame: CGRect(x: 100, y: 100, width: 300, height: 180)
        )
        let promptWindow = ShownWindow(
            number: 88,
            owner: 55,
            program: "/System/Library/CoreServices/AuthorizationPromptService.app",
            alpha: 1,
            frame: open.frame
        )
        let coverWindow = ShownWindow(
            number: 99,
            owner: 77,
            program: "/Applications/Cover.app",
            alpha: 1,
            frame: CGRect(x: 200, y: 200, width: 150, height: 80)
        )
        let targetPoint = CGPoint(x: 285, y: 235)
        #expect(SystemMacPromptFinder.isPointUnoccluded(at: targetPoint, in: open, among: [promptWindow]))
        #expect(!SystemMacPromptFinder.isPointUnoccluded(
            at: targetPoint,
            in: open,
            among: [coverWindow, promptWindow]
        ))
    }

    private func makeInspectorSnapshot(
        allowFrame: CGRect,
        onAllowPress: @escaping @Sendable () -> Bool
    ) -> MacPromptWindowSnapshot {
        MacPromptWindowSnapshot(
            texts: ["Allow Camera?"],
            buttons: [
                MacPromptButtonNode(
                    candidate: PromptButtonCandidate(
                        title: "Don't Allow",
                        frame: CGRect(x: 120, y: 220, width: 90, height: 30),
                        isDefault: false,
                        isCancel: true
                    ),
                    press: { false }
                ),
                MacPromptButtonNode(
                    candidate: PromptButtonCandidate(
                        title: "Allow",
                        frame: allowFrame,
                        isDefault: true,
                        isCancel: false
                    ),
                    press: onAllowPress
                )
            ]
        )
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

extension HostMacPromptTests {
    @Test("A password window in front does not hide a question about the screen [control:mac-prompt-screen-question]")
    func passwordWindowHidesNoQuestion() {
        func window(_ number: Int, _ program: String) -> ShownWindow {
            ShownWindow(number: number, owner: 40, program: program, alpha: 1, size: CGSize(width: 300, height: 180))
        }
        let question = "/System/Library/CoreServices/UserNotificationCenter.app/Contents/MacOS/Program"
        let password = "/System/Library/Frameworks/Security.framework/Versions/A/MachServices/SecurityAgent.bundle/x"
        let windows = [window(3, password), window(4, question), window(5, question)]
        #expect(SystemMacPromptFinder.openPrompt(among: windows) { _ in true }?.prompt == .password)
        let open = SystemMacPromptFinder.prompts(among: windows) { _ in true }
        #expect(open.filter(\.canAskAboutTheScreen).map(\.window) == [4, 5])
        #expect(SystemMacPromptFinder.prompts(among: windows) { _ in false }.isEmpty)
    }
}
