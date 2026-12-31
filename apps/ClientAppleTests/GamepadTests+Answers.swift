import CoreProtocol
import Foundation
import GameController
import Testing
@testable import VetroClient

extension GamepadTests {
    @Test(
        "Below an answer and App Lock, the gamepad lifts all and presses nothing [control:client-gamepad-covered]",
        arguments: Cover.allCases
    )
    private func coveredGamepadPressesNothing(cover: Cover) async throws {
        let (phone, pad) = try await openPad(lock: cover == .appLock ? AppLock.on.controller : nil)
        let store = phone.store
        let fire = GamepadState(rightTrigger: 255)
        let thumb = SyntheticDirectTouch(location: middle(.a, of: pad))
        pad.touchesBegan([thumb], with: nil)
        store.useGamepad { $0.controller = fire }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone).count == 2)

        try cover.open(on: store)
        #expect(!store.isWorkspaceFocused)
        try await waitForClientCondition(label: "each lift") { !store.holdsInputOnTheMac }
        pad.touchesMoved([thumb], with: nil)
        pad.touchesBegan([SyntheticDirectTouch(location: middle(.b, of: pad))], with: nil)
        store.useGamepad { $0.controller = .neutral }
        store.useGamepad { $0.controller = fire }
        await store.sendQueueTail?.value
        let sent = await inputs(of: phone)
        #expect(sent.count == 4)
        #expect(Set(sent.suffix(2).map(String.init(describing:))) == Set([
            InputEvent.key(scancode: MacKeycodeMap.space, isDown: false, modifiers: []),
            .device(.gameMouse(.button(.left, isDown: false)))
        ].map(String.init(describing:))))
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "After View-Only, a held part waits for its lift, and a free part presses [control:client-gamepad-after]",
        arguments: [false, true]
    )
    func partsFollowTheControllerDuringViewOnly(passwordFieldBeforeNextReport: Bool) async throws {
        let (phone, _) = try await openPad()
        let store = phone.store
        store.controllerConnected(true)
        store.useGamepad { $0.controller = GamepadState(buttons: .a) }
        await store.sendQueueTail?.value
        try await setInput(false, on: phone)
        store.useGamepad { $0.controller = .neutral }
        store.useGamepad { $0.controller = GamepadState(rightTrigger: 255) }
        try await setInput(true, on: phone)
        if passwordFieldBeforeNextReport {
            store.handleIncomingInputBlock(.passwordField)
            store.handleIncomingInputBlock(nil)
        }
        await store.sendQueueTail?.value
        let jump = InputEvent.key(scancode: MacKeycodeMap.space, isDown: true, modifiers: [])
        let lift = InputEvent.key(scancode: MacKeycodeMap.space, isDown: false, modifiers: [])
        #expect(await inputs(of: phone) == [jump, lift])

        store.useGamepad { $0.controller = GamepadState(rightTrigger: 255, buttons: .a) }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [jump, lift, jump])

        for share: UInt8 in [250, 80, 70, 0] {
            store.useGamepad { $0.controller = GamepadState(rightTrigger: share) }
        }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [jump, lift, jump, lift])
        store.useGamepad { $0.controller = GamepadState(rightTrigger: 255) }
        await store.sendQueueTail?.value
        #expect(await inputs(of: phone) == [
            jump, lift, jump, lift, .device(.gameMouse(.button(.left, isDown: true)))
        ])
        store.useGamepad { $0.controller = .neutral }
        await store.disconnect(reason: "test complete")
    }

    @Test(
        "A held right stick turns the view again only after its middle [control:client-gamepad-turn-waits]",
        arguments: Pause.allCases
    )
    private func heldStickTurnsOnlyAfterItsMiddle(pause: Pause) async throws {
        let (phone, _) = try await openPad(lock: pause == .appLock ? AppLock.on.controller : nil)
        let store = phone.store
        store.controllerConnected(true)
        let isTurning = { (right: Double) in
            store.useGamepad { $0.controller = GamepadState(rightStick: GamepadStick(right: right, up: 0)) }
            return store.productivity.deviceTouches.gamepad.turning != nil
        }
        #expect(isTurning(1))
        try await pause.start(on: store)
        #expect(store.productivity.deviceTouches.gamepad.turning == nil)
        #expect(!isTurning(0.95))
        try await pause.end(on: phone)
        #expect(!isTurning(1))
        #expect(!isTurning(0))
        #expect(isTurning(1))
        #expect(!isTurning(0))
        await store.disconnect(reason: "test complete")
    }

    @Test("A right stick that leaves its middle below a panel waits too [control:client-gamepad-turn-covered]")
    func stickThatMovesBelowAPanelWaits() {
        var touches = GamepadTouches()
        let rates = [(1.0, false), (1, true), (0.2, true), (1, true)].map { right, canPress in
            touches.controller = GamepadState(rightStick: GamepadStick(right: right, up: 0))
            _ = touches.partsThatPress(canPress: canPress)
            return touches.turnRate.width
        }
        #expect(rates[0] == 0 && rates[1] == 0)
        #expect(rates[2] < 0.25 && rates[3] == 1)
    }

    @Test("A part that was down at the end of a Session is up in the next one [control:client-gamepad-next-session]")
    func nextSessionStartsWithNoHeldPart() async throws {
        let (phone, _) = try await openPad()
        let store = phone.store
        store.controllerConnected(true)
        store.useGamepad {
            $0.controller = GamepadState(rightStick: GamepadStick(right: 1, up: 0), rightTrigger: 255)
        }
        #expect(store.productivity.deviceTouches.gamepad.turning != nil)

        await store.disconnect(reason: "test complete")
        let touches = store.productivity.deviceTouches.gamepad
        #expect(touches.state == .neutral && touches.turnRate == .zero)
        #expect(touches.endedParts.isEmpty && touches.turning == nil)
    }

    @Test("A reader that stops lets go of its controller and reports no state [control:client-controller-reader]")
    func stoppedReaderLetsGo() {
        let controller = GCController.withExtendedGamepad()
        var reports: [GamepadState?] = []
        weak var released: ControllerReader?
        do {
            let reader = ControllerReader()
            released = reader
            reader.read(controller) { reports.append($0) }
            reader.stop()
        }
        #expect(reports == [.neutral, nil])
        #expect(controller.input.inputStateAvailableHandler == nil)
        #expect(released == nil)
    }
}

private enum Pause: CaseIterable {
    case approval
    case appLock
    case passwordField

    @MainActor
    func start(on store: WorkspaceStore) async throws {
        switch self {
        case .approval:
            try Cover.approval.open(on: store)
        case .appLock:
            try Cover.appLock.open(on: store)
        case .passwordField:
            store.handleIncomingInputBlock(.passwordField)
        }
    }

    @MainActor
    func end(on phone: DisplayFocusClientFixture) async throws {
        let store = phone.store
        switch self {
        case .approval:
            try store.leaveApproval(#require(store.approvalCard?.id))
        case .appLock:
            await store.handleScenePhaseChange(.active)
            #expect(await store.unlockWithFaceID())
            let screen = try makeDisplayInfo(id: 1, width: 640, height: 360)
            try await enqueueSurfaceAndKeyframe(on: phone.transport, info: screen, revision: 2, requestID: nil)
        case .passwordField:
            store.handleIncomingInputBlock(nil)
        }
        try await waitForClientCondition(label: "the picture") {
            store.isWorkspaceFocused && store.readyInputSurfaceRevision != nil
        }
    }
}

private enum Cover: CaseIterable {
    case approval
    case jobQuestion
    case askQuestion
    case appLock

    @MainActor
    func open(on store: WorkspaceStore) throws {
        let id = UUID()
        switch self {
        case .approval:
            let request = try ApprovalRequest.sample()
            store.applyApprovalControl(.approvalRequest(request))
            store.openApproval(request.id)
        case .jobQuestion:
            let dialog = try JobDialog(id: UUID(), title: "Replace?", message: "", choices: .openOnly(.needsMore))
            store.jobs.board.follow(id)
            try store.applyJobControl(.jobState(JobState(id: id, app: "Film", title: "", phase: .asks(dialog))))
            store.openJobQuestion()
        case .askQuestion:
            store.ask.id = id
            store.ask.state = .looking
            try store.applyAskControl(.askState(id: id, .needsText(.sample("Search", kind: .field))))
        case .appLock:
            store.applyScenePhaseChangeSynchronously(.background)
        }
    }
}
