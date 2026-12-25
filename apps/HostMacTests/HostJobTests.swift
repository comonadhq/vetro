import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@Suite("The phone follows one job of the Mac and presses a real button", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostJobTests {
    @Test("The phone follows the front window, reads its question and presses one button [control:host-job-press]")
    func phoneFollowsAndPresses() async throws {
        let mac = try await JobMac.start()
        defer { Task { await mac.harness.stop() } }

        try await mac.follow()
        #expect(try await mac.nextPhase() == .running(.percent(20)))
        mac.windows.changeFirst([.window("Film.mov", [.bar(60)])])
        #expect(try await mac.nextPhase() == .running(.percent(60)))
        mac.windows.changeFirst([.window("Film.mov", [.sheet(JobMac.question)])])
        let dialog = try await mac.nextDialog()
        #expect(dialog.title == "Replace the file?")
        #expect(try dialog.choices == .buttons([
            DialogButton(title: "Replace", isEnabled: true),
            DialogButton(title: "Keep Both", isEnabled: true)
        ]))

        #expect(try await mac.answer(.press(button: 1), to: dialog.id) == .done)
        #expect(mac.windows.pressed == ["Keep Both"])
        let lines = mac.harness.auditLog.readEntries()
        #expect(lines.map(\.result) == ["started", "pressed"])
        #expect(String(describing: lines).contains("dialog_button"))
        #expect(!String(describing: lines).contains("Keep Both"))
    }

    @Test("A question that the person answered does not come back while the app is busy [control:host-job-busy]")
    func answeredQuestionStaysAway() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)])
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        let dialog = try await mac.nextDialog()
        mac.windows.state.withLock { $0.failureAfterPress = .noAnswer }
        #expect(try await mac.answer(.press(button: 0), to: dialog.id) == .done)

        try await Task.sleep(for: .milliseconds(200))
        mac.windows.changeFirst([.window("Film.mov", [.bar(70)])])
        mac.windows.state.withLock { $0.failure = nil }
        #expect(try await mac.nextPhase() == .running(.percent(70)))
    }

    @Test("A dialog that changed before the answer gets no press [control:host-job-changed]")
    func changedDialogGetsNoPress() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)], interval: .seconds(30))
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        let dialog = try await mac.nextDialog()

        mac.windows.edit("AXStaticText") { $0.text = "Erase the disk?" }
        #expect(try await mac.answer(.press(button: 0), to: dialog.id) == .dialogChanged)
        #expect(try await mac.answer(.press(button: 0), to: UUID()) == .dialogChanged)
        #expect(mac.windows.pressed.isEmpty)
        #expect(mac.harness.auditLog.readEntries().isEmpty)
    }

    @Test("A blocked Mac presses nothing and sends no names until the block ends [control:host-job-blocked]")
    func blockedMacPressesNothing() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)])
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        let dialog = try await mac.nextDialog()

        mac.harness.powerPort.setSecureEventInputEnabled(true)
        let hidden = try await mac.nextState()
        #expect(hidden.title.isEmpty)
        #expect(try hidden.phase == .asks(JobDialog(
            id: dialog.id,
            title: "",
            message: "",
            choices: .openOnly(.notShown)
        )))
        #expect(try await mac.answer(.press(button: 0), to: dialog.id) == .inputBlocked(.passwordField))
        #expect(mac.windows.pressed.isEmpty)

        mac.harness.powerPort.setSecureEventInputEnabled(false)
        #expect(try await mac.nextDialog() == dialog)
    }

    @Test("A dialog that needs more than a button only opens on the Mac [control:host-job-open]")
    func dialogWithAFieldOnlyOpens() async throws {
        let field: [FakePart] = [.text("Name"), FakePart(role: "AXTextField"), .button("OK")]
        let mac = try await JobMac.start(showing: [.sheet(field)])
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        let dialog = try await mac.nextDialog()

        #expect(dialog.choices == .openOnly(.needsMore))
        #expect(try await mac.answer(.press(button: 0), to: dialog.id) == .dialogChanged)
        #expect(try await mac.answer(.open, to: dialog.id) == .done)
        #expect(mac.windows.pressed.isEmpty)
        #expect(mac.windows.state.withLock { $0.broughtToFront } == ["Film.mov"])
    }

    @Test("A closed window ends the job, and a new follow starts again [control:host-job-end]")
    func closedWindowEndsTheJob() async throws {
        let mac = try await JobMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        _ = try await mac.nextState()

        mac.windows.removeWindow()
        #expect(try await mac.nextPhase() == .ended(.windowClosed))
        #expect(mac.harness.controller.productivity.job == nil)

        try await mac.follow()
        #expect(try await mac.nextPhase() == .ended(.noWindow))
        mac.harness.powerPort.setScreenLocked(true)
        try await mac.follow()
        #expect(try await mac.nextPhase() == .ended(.notAllowedNow))
    }

    @Test("A button that is not ready in 4 seconds gets no late press [control:host-job-late-press]")
    func latePressDoesNotCome() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)], interval: .seconds(30))
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        let dialog = try await mac.nextDialog()
        let (clockBox, auditLog) = (mac.harness.clockBox, mac.harness.auditLog)
        mac.windows.state.withLock { state in
            state.beforeWindowPart = {
                if !auditLog.readEntries().isEmpty {
                    clockBox.advance(by: 5)
                }
            }
        }

        #expect(try await mac.answer(.press(button: 0), to: dialog.id) == .notReady)
        #expect(mac.windows.pressed.isEmpty)
        #expect(auditLog.readEntries().map(\.result).first == "started")
    }

    @Test("Stop ends the looks at the window [control:host-job-stop]")
    func stopEndsTheLooks() async throws {
        let mac = try await JobMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.follow()
        _ = try await mac.nextState()

        try await mac.send(.jobRequest(.stop(id: UUID())))
        try await mac.send(.ping(timestampMs: 1))
        try await mac.harness.awaitPong(timestampMs: 1)
        #expect(mac.harness.controller.productivity.job != nil)

        try await mac.send(.jobRequest(.stop(id: mac.jobID)))
        try await mac.send(.ping(timestampMs: 2))
        try await mac.harness.awaitPong(timestampMs: 2)
        #expect(mac.harness.controller.productivity.job == nil)
    }
}

@MainActor
private struct JobMac {
    let harness: BiometricUnlockTestHarness
    let windows: FakeWindows
    let revision: UInt64
    let jobID = UUID()

    static let question: [FakePart] = [.text("Replace the file?"), .button("Replace"), .button("Keep Both")]

    static func start(
        showing parts: [FakePart] = [.bar(20)],
        interval: Duration = .milliseconds(20)
    ) async throws -> Self {
        let windows = FakeWindows([.window("Film.mov", parts)])
        let observer = FakeFrontmostAppObserver()
        observer.front = try FrontApp(
            processID: FakeWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.film"), name: "Film"),
            opensWebPages: false
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer, accessibilityPort: windows)
        )
        harness.controller.productivity.jobLookInterval = interval
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        return Self(harness: harness, windows: windows, revision: revision)
    }

    func follow() async throws {
        try await send(.jobRequest(.follow(id: jobID)))
    }

    func nextState() async throws -> JobState {
        try await harness.awaitMessage { message in
            if case let .jobState(state) = message { state } else { nil }
        }
    }

    func nextPhase() async throws -> JobPhase {
        try await nextState().phase
    }

    func nextDialog() async throws -> JobDialog {
        try await harness.awaitMessage { message in
            guard case let .jobState(state) = message, case let .asks(dialog) = state.phase else {
                return nil
            }
            return dialog
        }
    }

    func answer(_ action: JobAction, to dialogID: UUID) async throws -> JobAnswerResult {
        try await send(.jobRequest(.answer(
            JobAnswer(jobID: jobID, dialogID: dialogID, surfaceRevision: revision, action: action)
        )))
        return try await harness.awaitMessage { message in
            if case .jobAnswerResult(dialogID, let result) = message { result } else { nil }
        }
    }

    func send(_ message: ControlMessage) async throws {
        try await harness.client.sendFrame(WireFrame(channel: .control, payload: message.encode()))
    }
}
