import CoreProtocol
import Foundation
import NetworkAdapters
import Synchronization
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

    @Test("An answer that lifts a held key tells the phone one time [control:host-job-lifts]")
    func answerTellsThePhoneOfItsLift() async throws {
        let mac = try await JobMac.start(showing: [.sheet(JobMac.question)])
        defer { Task { await mac.harness.stop() } }
        let shift = InputEvent.key(scancode: 0x38, isDown: true, modifiers: [.shift])
        let input = try SurfaceInput(surfaceRevision: mac.revision, event: shift)
        try await mac.harness.client.sendFrame(WireFrame(channel: .input, payload: input.encode()))
        try await waitUntilMain { await mac.harness.controller.inputEngine.hasHeldInputs }

        try await mac.follow()
        let dialog = try await mac.nextDialog()
        #expect(try await mac.answer(.press(button: 0), to: dialog.id) == .done)
        try await waitUntilMain { mac.harness.messagesOfALift() == 1 }
        #expect(await !mac.harness.controller.inputEngine.hasHeldInputs)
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
        #expect(try await mac.answer(.press(button: 0), to: UUID(), sign: 1) == .dialogChanged)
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
        try await waitUntilMain { mac.harness.controller.productivity.job == nil }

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

    @Test("A slow app holds no input while Follow starts, and Stop ends that start [control:host-job-start-apart]")
    func slowAppHoldsNoInput() async throws {
        let mac = try await JobMac.start()
        defer { Task { await mac.harness.stop() } }
        let hold = DispatchSemaphore(value: 0)
        let reads = Mutex(0)
        mac.windows.state.withLock { state in
            state.beforeWindowPart = {
                if reads.withLock({ $0 += 1
                    return $0 }) == 1 {
                    hold.wait()
                }
            }
        }
        try await mac.follow()
        try await waitUntilMain { reads.withLock { $0 } == 1 }

        try await mac.send(.ping(timestampMs: 7))
        try await mac.nextPong(7)
        try await mac.send(.jobRequest(.stop(id: mac.jobID)))
        let second = UUID()
        try await mac.send(.jobRequest(.follow(id: second)))
        try await mac.send(.ping(timestampMs: 8))
        try await mac.nextPong(8)
        #expect(mac.harness.controller.productivity.job == nil)
        hold.signal()

        #expect(try await mac.nextState().id == second)
        #expect(mac.harness.controller.productivity.job?.tracker.id == second)
    }
}
