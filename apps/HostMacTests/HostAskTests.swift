import AskEngine
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import AccessibilityReader
@testable import VetroHost

@Suite("The Mac finds one step and does it only after an approval", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostAskTests {
    @Test("An approved step happens one time, and the log has no word of the person [control:host-ask-step]")
    func approvedStepHappensOnce() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }

        try await mac.ask("please press Preview")
        #expect(try await mac.nextState() == .looking)
        #expect(try await mac.nextState() == .proposed)
        let request = try await mac.nextStep()
        #expect(request.step.target.name == "Preview")
        #expect(request.step.action == .press)
        #expect(!request.step.isFoundByAI)
        #expect(mac.windows.pressed.isEmpty)
        try await mac.answer(request.approval, .approved)

        #expect(try await mac.nextState() == .ended(.done))
        #expect(mac.windows.pressed == ["Preview"])
        let entries = mac.harness.auditLog.readEntries()
        #expect(entries.map(\.result) == ["started", "done"])
        let log = String(describing: entries)
        #expect(log.contains("ask_press") && log.contains("Letter"))
        #expect(!log.contains("please") && !log.contains("Preview"))
    }

    @Test("Ask is off at first and reads nothing [control:host-ask-off]")
    func askIsOffAtFirst() async throws {
        let mac = try await AskMac.start(isOn: false)
        defer { Task { await mac.harness.stop() } }
        #expect(!HostAskServices.inMemory().settings.isOn)
        mac.windows.state.withLock { $0.failure = .gone }

        try await mac.ask("press Preview")
        #expect(try await mac.nextState() == .ended(.turnedOff))
    }

    @Test("A denied step and a changed screen give 0 presses [control:host-ask-refused]")
    func deniedAndChangedStepsDoNothing() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("Preview")
        try await mac.answer(mac.nextStep().approval, .denied)
        #expect(try await mac.nextEnd() == .denied)

        try await mac.ask("Preview")
        let request = try await mac.nextStep()
        mac.windows.edit("AXButton") { $0.title = "Send" }
        try await mac.answer(request.approval, .approved)
        #expect(try await mac.nextEnd() == .changed)
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test("With two targets the person chooses, and then approves [control:host-ask-choose]")
    func personChoosesBetweenTwoTargets() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("Next Page")
        guard case let .choose(targets) = try await mac.stateAfterLooking() else {
            Issue.record("The Mac did not ask which one")
            return
        }
        #expect(targets.map(\.name) == ["Next Page", "Next Page"])
        #expect(targets[0].frame != targets[1].frame)

        try await mac.send(.choose(1))
        let request = try await mac.nextStep()
        #expect(request.step.target == targets[1])
        try await mac.answer(request.approval, .approved)
        #expect(try await mac.nextEnd() == .done)
    }

    @Test("A field asks for the text, and the step shows all of it [control:host-ask-text]")
    func fieldAsksForTheText() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("click Search")
        guard case let .needsText(target) = try await mac.stateAfterLooking() else {
            Issue.record("The Mac did not ask for the text")
            return
        }
        #expect(target.name == "Search")

        try await mac.send(.text("Oat milk"))
        let request = try await mac.nextStep()
        #expect(request.step.action == .type("Oat milk"))
        try await mac.answer(request.approval, .approved)
        #expect(try await mac.nextEnd() == .done)
        #expect(mac.windows.state.withLock { $0.typed } == ["Search: Oat milk"])
        #expect(!String(describing: mac.harness.auditLog.readEntries()).contains("Oat"))
    }

    @Test(
        "A step that the Mac does not know stays with the finger, also with a model [control:host-ask-finger]"
    )
    func unknownStepStaysWithTheFinger() async throws {
        let mac = try await AskMac.start(model: FixedAnswer("Archive (button)"))
        defer { Task { await mac.harness.stop() } }
        for (words, isFromTheModel) in [("Archive", false), ("make it go away", true)] {
            try await mac.ask(words)
            guard case let .forYourFinger(target, isFoundByAI) = try await mac.nextEnd() else {
                Issue.record("The Mac did not leave \(words) to the finger")
                return
            }
            #expect(target.name == "Archive")
            #expect(isFoundByAI == isFromTheModel)
        }
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test(
        "No name of a control leaves a Mac that closed during the look [control:host-ask-no-names]",
        arguments: ["Archive", "Preview", "Next Page", "Search"], ClosedMac.allCases
    )
    func closedMacSendsNoName(name: String, closed: ClosedMac) async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        let port = mac.harness.powerPort
        mac.windows.state.withLock { $0.beforeScreenPart = { closed.close(port) } }

        try await mac.ask(name)
        #expect(try await mac.nextEnd() == .blocked(closed.reason))
        try await waitUntilMain { mac.harness.controller.ask.task == nil }
        try await mac.harness.send(.ping(timestampMs: 7))
        try await mac.harness.awaitPong(timestampMs: 7)

        let sent = mac.harness.capturedWirePayloads()
        #expect(!sent.isEmpty && sent.allSatisfy { $0.firstRange(of: Data(name.utf8)) == nil })
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test("A request of a step that cannot go out ends at once [control:host-ask-request-ends]")
    func requestThatCannotGoOutEnds() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        let frame = try PictureFrame(x: 0, y: 0, width: 100, height: 100)
        let target = try AskTarget(name: "Preview", kind: .button, frame: frame, isInWebPage: false)
        let step = try AskStep(app: "Letter", target: target, action: .press, isFoundByAI: false)
        mac.harness.powerPort.setSecureEventInputEnabled(true)

        let controller = mac.harness.controller
        let asking = Task { await controller.askPhone(.askStep(step)) { _ in .done } }
        defer { asking.cancel() }

        try await waitUntilMain { mac.harness.auditLog.readEntries().map(\.result) == ["withdrawn"] }
    }

    @Test("A step of the model says that an AI found it [control:host-ask-model]")
    func stepOfTheModelSaysSo() async throws {
        let mac = try await AskMac.start(model: FixedAnswer("Preview (button)"))
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("keep my work")
        #expect(try await mac.nextStep().step.isFoundByAI)
        try await mac.send(.stop)
        #expect(try await mac.nextEnd() == .stopped)
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test(
        "Each stop ends the task, and a later approval does nothing [control:host-ask-ends]",
        arguments: AskStop.allCases
    )
    func eachStopEndsTheTask(stop: AskStop) async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("Preview")
        let request = try await mac.nextStep()

        switch stop {
        case .person: try await mac.send(.stop)
        case .lock: mac.harness.powerPort.setScreenLocked(true)
        case .passwordField: mac.harness.powerPort.setSecureEventInputEnabled(true)
        case .viewOnly: await mac.harness.controller.setViewOnly(true)
        case .silence: mac.harness.clockBox.advance(by: 2)
        case .finger: try await mac.click()
        case .turnedOff: mac.harness.controller.turnAsk(false)
        case .newPicture: try await mac.changePicture()
        }
        #expect(try await mac.nextEnd() == stop.end)
        try await mac.answer(request.approval, .approved)
        try await mac.harness.send(.ping(timestampMs: 5))
        try await mac.harness.awaitPong(timestampMs: 5)
        #expect(mac.windows.pressed.isEmpty)
        #expect(mac.harness.controller.ask.task == nil)
    }

    @Test(
        "A mere move of the pointer leaves the task alone [control:host-ask-pointer-move]",
        arguments: [
            InputEvent.pointerMove(normalizedX: 0.2, normalizedY: 0.7),
            .device(.pencil(.leave)),
            .device(.gameMouse(.turn(deltaX: 4, deltaY: 0)))
        ]
    )
    func pointerMoveLeavesTheTask(move: InputEvent) async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("Preview")
        let request = try await mac.nextStep()

        try await mac.sendInput(move)
        try await mac.answer(request.approval, .approved)

        #expect(try await mac.nextEnd() == .done)
        #expect(mac.windows.pressed == ["Preview"])
    }

    @Test("A step that lifts a held key tells the phone one time [control:host-ask-lifts]")
    func stepTellsThePhoneOfItsLift() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.sendInput(.key(scancode: 0x38, isDown: true, modifiers: [.shift]))
        try await waitUntilMain { await mac.harness.controller.inputEngine.hasHeldInputs }

        try await mac.ask("Preview")
        try await mac.answer(mac.nextStep().approval, .approved)
        #expect(try await mac.nextEnd() == .done)
        try await waitUntilMain { mac.harness.messagesOfALift() == 1 }
        #expect(await !mac.harness.controller.inputEngine.hasHeldInputs)
    }

    @Test("A stop that comes after the approval still stops the press [control:host-ask-late-stop]")
    func lateStopStopsThePress() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("Preview")
        let request = try await mac.nextStep()
        let stop = try #require(mac.harness.controller.ask.task?.stop)
        mac.windows.state.withLock { $0.beforeScreenPart = { stop.set() } }

        try await mac.answer(request.approval, .approved)

        #expect(try await mac.nextEnd() == .stopped)
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test(
        "A right that ends in the last moment stops the step [control:host-ask-last-right]",
        arguments: LostRight.allCases
    )
    func rightThatEndsStopsTheStep(right: LostRight) async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("Preview")
        let request = try await mac.nextStep()
        let take = right.taking(from: mac.harness.controller)
        mac.windows.state.withLock { $0.beforeScreenPart = take }

        try await mac.answer(request.approval, .approved)

        #expect(try await mac.nextEnd() == .stopped)
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test("This version gives Ask no model, so only an exact name finds a step [control:host-ask-no-model]")
    func liveAskHasNoModel() throws {
        let name = "vetro-ask-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(HostAskServices.live(defaults: defaults).model == nil)
    }

    @Test("A press that is not ready in the time of the request does not come later [control:host-ask-late-press]")
    func latePressDoesNotCome() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("Preview")
        let request = try await mac.nextStep()
        let clockBox = mac.harness.clockBox
        mac.windows.state.withLock { $0.beforeScreenPart = { clockBox.advance(by: 121) } }

        try await mac.answer(request.approval, .approved)

        #expect(try await mac.harness.nextApprovalEnd().end == .expired)
        #expect(mac.windows.pressed.isEmpty)
    }

    @Test(
        "A press that started gives its own result to the phone [control:host-ask-press-result]",
        arguments: EventDuringPress.allCases
    )
    func startedPressKeepsItsResult(event: EventDuringPress) async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        try await mac.ask("Preview")
        let request = try await mac.nextStep()
        let controller = mac.harness.controller
        let sessionID = try #require(controller.activeSessionID)
        let host = try #require(controller.sessionArbiter)
        let engine = controller.inputEngine
        mac.windows.state.withLock { state in
            state.afterPress = {
                Task {
                    switch event {
                    case .newPicture: await engine.invalidateSurface(sessionID: sessionID, reason: .geometryChanged)
                    case .finger: await controller.stopAsk(.fingerTookOver, sessionID: sessionID, on: host)
                    case .turnedOff: await controller.turnAsk(false)
                    }
                }
                Thread.sleep(forTimeInterval: 0.6)
            }
        }

        try await mac.answer(request.approval, .approved)

        #expect(try await mac.nextEnd() == .done)
        #expect(mac.windows.pressed == ["Preview"])
    }

    @Test("While another request is open, the phone says so [control:host-ask-busy]")
    func otherRequestIsNamed() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        let test = Task { await mac.harness.controller.askPhone(.test) { _ in .done } }
        _ = try await mac.harness.nextApprovalRequest()

        try await mac.ask("Preview")

        #expect(try await mac.nextEnd() == .otherRequestOpen)
        mac.harness.controller.approvalDesk.withdraw(forSession: nil)
        #expect(await test.value == .ended(.withdrawn))
    }

    @Test("A control under another window is not offered [control:host-ask-covered]")
    func coveredControlIsNotOffered() async throws {
        let mac = try await AskMac.start()
        defer { Task { await mac.harness.stop() } }
        mac.windows.cover()
        try await mac.ask("Preview")
        #expect(try await mac.nextEnd() == .notInPicture)
        mac.windows.state.withLock { $0.cover = nil }
        try await mac.ask("Far")
        #expect(try await mac.nextEnd() == .notInPicture)
    }
}

enum AskStop: CaseIterable {
    case person
    case lock
    case passwordField
    case viewOnly
    case silence
    case finger
    case turnedOff
    case newPicture

    var end: AskEnd {
        switch self {
        case .person: .stopped
        case .lock: .blocked(.screenLocked)
        case .passwordField: .blocked(.passwordField)
        case .viewOnly: .blocked(.viewOnly)
        case .silence: .lost
        case .finger: .fingerTookOver
        case .turnedOff: .turnedOff
        case .newPicture: .changed
        }
    }
}

enum ClosedMac: CaseIterable {
    case locked
    case passwordField

    var reason: InputBlockReason {
        self == .locked ? .screenLocked : .passwordField
    }

    func close(_ port: UnlockTestPowerPort) {
        switch self {
        case .locked: port.setScreenLocked(true)
        case .passwordField: port.setSecureEventInputEnabled(true)
        }
    }
}

private struct FixedAnswer: AskModel {
    let state = AskModelState.ready
    let answer: String

    init(_ answer: String) {
        self.answer = answer
    }

    func pick(from _: [String], for _: String, in _: String) async throws(AskModelFailure) -> String? {
        answer
    }
}

@MainActor
private final class AskMac {
    let harness: BiometricUnlockTestHarness
    let windows: FakeJobWindows
    let revision: UInt64
    private var id = UUID()

    init(harness: BiometricUnlockTestHarness, windows: FakeJobWindows, revision: UInt64) {
        self.harness = harness
        self.windows = windows
        self.revision = revision
    }

    static func start(isOn: Bool = true, model: (any AskModel)? = nil) async throws -> AskMac {
        let windows = FakeJobWindows([.window("Letter", [
            .button("Preview").placed(x: 100, y: 100),
            .button("Archive").placed(x: 200, y: 100),
            .button("Next Page").placed(x: 300, y: 100),
            .button("Next Page").placed(x: 300, y: 200),
            .button("Far").placed(x: 90000, y: 100),
            FakePart(role: "AXTextField", title: "Search", frame: CGRect(x: 100, y: 200, width: 90, height: 20))
        ])])
        let observer = FakeFrontmostAppObserver()
        observer.front = try FrontApp(
            processID: FakeJobWindows.processID,
            app: MenuApp(bundleID: FrontmostAppBundleID("com.example.letter"), name: "Letter"),
            opensWebPages: false
        )
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            productivityServices: HostProductivityServices(frontmostAppObserver: observer, accessibilityPort: windows)
        )
        let revision = try await harness.awaitNextSurfaceOutcome().surfaceRevision
        harness.controller.ask = HostAskState(services: HostAskServices(settings: HostAskSettings(), model: model))
        harness.controller.turnAsk(isOn)
        return AskMac(harness: harness, windows: windows, revision: revision)
    }

    func ask(_ words: String) async throws {
        id = UUID()
        try await send(.start(AskText(words)))
    }

    func send(_ request: AskRequest) async throws {
        try await harness.send(.askRequest(id: id, request))
    }

    func nextState() async throws -> AskState {
        try await harness.awaitMessage { [id] message in
            if case .askState(id, let state) = message { state } else { nil }
        }
    }

    func stateAfterLooking() async throws -> AskState {
        #expect(try await nextState() == .looking)
        return try await nextState()
    }

    func nextEnd() async throws -> AskEnd {
        try await harness.awaitMessage { [id] message in
            if case .askState(id, .ended(let end)) = message { end } else { nil }
        }
    }

    func nextStep() async throws -> (approval: ApprovalRequest, step: AskStep) {
        try await harness.awaitMessage { message in
            guard case let .approvalRequest(request) = message, case let .askStep(step) = request.subject else {
                return nil
            }
            return (request, step)
        }
    }

    func answer(_ request: ApprovalRequest, _ decision: ApprovalDecision) async throws {
        try await harness.answer(request, decision)
    }

    func changePicture() async throws {
        let sessionID = try #require(harness.controller.activeSessionID)
        await harness.controller.inputEngine.invalidateSurface(sessionID: sessionID, reason: .geometryChanged)
    }

    func click() async throws {
        try await sendInput(.pointerButton(button: .left, isDown: true, normalizedX: 0.5, normalizedY: 0.5))
    }

    func sendInput(_ event: InputEvent) async throws {
        let input = try SurfaceInput(surfaceRevision: revision, event: event)
        try await harness.client.sendFrame(WireFrame(channel: .input, payload: input.encode()))
    }
}

enum EventDuringPress: CaseIterable, Sendable {
    case newPicture
    case finger
    case turnedOff
}
