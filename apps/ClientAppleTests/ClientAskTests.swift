import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    @Test("Show Me requests a highlight after authentication", arguments: AppLock.allCases)
    func guidance(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        phone.store.startAsk("Preview then Save", guidance: true)
        #expect(phone.store.ask.checkTask == nil)
        phone.store.startAsk("Preview", guidance: true)
        #expect(await phone.requests().isEmpty)
        try await phone.finishCheck(.authenticated)
        try await waitForCondition { await !phone.requests().isEmpty }
        #expect(try await phone.requests().first?.request == .locate(AskText("Preview")))
    }

    @Test(
        "Ask starts only after a match, and the phone then gives signs [control:client-ask-start]",
        arguments: AppLock.allCases
    )
    func askStartsAfterAMatch(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        phone.store.startAsk("press Save")
        phone.store.startAsk("press Save")
        #expect(await phone.requests().isEmpty)
        try await phone.finishCheck(.failed)
        #expect(phone.store.ask.problem?.key == "Ask did not start, because the check did not finish.")
        #expect(await phone.requests().isEmpty)

        phone.store.startAsk("press Save")
        try await phone.finishCheck(.authenticated)
        try await waitForCondition { await phone.requests().contains { $0.request == .alive } }
        #expect(try await phone.requests().first?.request == .start(AskText("press Save")))
        #expect(await phone.requests().filter { $0.request != .alive }.count == 1)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A start that Vetro refuses says why [control:client-ask-refused]",
        arguments: AppLock.allCases
    )
    func refusedStartSaysWhy(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        phone.store.startAsk(String(repeating: "a", count: AskWireLimits.maxRequestBytes + 1))
        #expect(phone.store.ask.problem?.key == "This request is too long. Use fewer words.")

        phone.store.startAsk("press\nSave")
        phone.store.handleIncomingInputBlock(.passwordField)
        try await phone.finishCheck(.authenticated)
        #expect(phone.store.ask.problem?.key == "Ask did not start, because the Mac was not ready. Try again.")
        #expect(phone.checkCount == 1)
        #expect(await phone.requests().isEmpty)

        phone.store.handleIncomingInputBlock(nil)
        let request = try ApprovalRequest.sample()
        phone.store.applyApprovalControl(.approvalRequest(request))
        phone.store.openApproval(request.id)
        phone.store.approvalPanelAppeared(at: .now - .seconds(1))
        phone.store.approvalEndWasSeen(request.id)
        phone.store.approve(request.id)
        phone.store.startAsk("press Save")
        #expect(phone.store.ask.problem?.key == "Finish the open Face ID or Touch ID check first. Then ask again.")
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "The step opens by itself, and only Every Time checks the person again for Do It [control:client-ask-do-it]",
        arguments: AppLock.allCases, MacActionBiometricPolicy.allCases
    )
    func doItChecksAgainOnlyWithEveryTime(lock: AppLock, policy: MacActionBiometricPolicy) async throws {
        let phone = try await askPhone(lock)
        phone.store.setMacActionBiometricPolicy(policy)
        let id = try await phone.start("press Save")
        let checksBeforeTheStep = phone.checkCount
        try await phone.receive(id, .proposed)
        let step = try AskStep(app: "Letter", target: .sample("Save"), action: .press, isFoundByAI: false)
        let request = try ApprovalRequest.sample(subject: .askStep(step))
        phone.store.applyApprovalControl(.approvalRequest(request))
        #expect(phone.store.isApprovalPanelOpen)
        #expect(phone.store.askTargets.map(\.name) == ["Save"])
        phone.store.approvalEndWasSeen(request.id)
        phone.store.approve(request.id)
        #expect(await phone.answers().isEmpty)

        phone.store.approvalPanelAppeared(at: .now - .seconds(1))
        phone.store.approve(request.id)
        if policy == .everyAction {
            try await waitForCondition { phone.checkCount == checksBeforeTheStep + 1 }
            #expect(await phone.answers().isEmpty)
            try await phone.finishStepCheck(.authenticated)
        }
        try await waitForCondition { await phone.answers().count == 1 }
        #expect(await phone.answers().first?.decision == .approved)
        #expect(phone.checkCount == checksBeforeTheStep + (policy == .everyAction ? 1 : 0))
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A choice and a text go to the Mac one time [control:client-ask-choose]",
        arguments: AppLock.allCases
    )
    func choiceAndTextGoOnce(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        let id = try await phone.start("Next")
        let targets = try [AskTarget.sample("Next"), AskTarget.sample("Next", x: 9000)]
        phone.store.applyAskControl(.askState(id: id, .choose(targets)))
        #expect(phone.store.isAskPanelOpen)
        #expect(phone.store.askTargets == targets)
        #expect(!phone.store.isWorkspaceFocused)

        await phone.store.chooseAskTarget(0)
        #expect(phone.store.isAskPanelOpen)
        phone.store.ask.rest = TapRest()
        await phone.store.chooseAskTarget(1)
        await phone.store.chooseAskTarget(0)
        try await phone.receive(id, .needsText(.sample("Search", kind: .field)))
        await phone.store.sendAskTyped()
        phone.store.ask.typed = String(repeating: "é", count: 513)
        #expect(phone.store.ask.isTypedTooLong)
        await phone.store.sendAskTyped()
        phone.store.ask.typed = "Oat milk"
        await phone.store.sendAskTyped()
        await phone.store.sendAskTyped()

        #expect(await phone.requests().map(\.request).filter { $0 != .alive }.dropFirst() == [
            .choose(1),
            .text("Oat milk")
        ])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A step for the finger leaves the picture free and goes away after the click [control:client-ask-finger]",
        arguments: AppLock.allCases, StepClick.allCases
    )
    func fingerStepLeavesThePictureFree(lock: AppLock, click: StepClick) async throws {
        let phone = try await askPhone(lock)
        let id = try await phone.start("press Delete")
        let target = try AskTarget.sample("Delete")
        try await phone.receive(id, .ended(.forYourFinger(target, isFoundByAI: true)))

        #expect(!phone.store.isAskPanelOpen)
        #expect(phone.store.askTargets == [target])
        let picture = CGSize(width: 402, height: 226)
        #expect(phone.store.isFingerStripLow(on: picture, above: picture.height))
        #expect(!phone.store.isFingerStripLow(on: picture, above: 40))
        let below = try AskTarget.sample("Delete", y: 50000)
        phone.store.ask.state = .ended(.forYourFinger(below, isFoundByAI: true))
        #expect(!phone.store.isFingerStripLow(on: picture, above: picture.height))
        phone.store.closeFingerStep(after: [
            .pointerMove(normalizedX: 0.5, normalizedY: 0.5),
            .pointerButton(button: .right, isDown: false, normalizedX: 0.5, normalizedY: 0.5),
            .device(.pencil(.leave)),
            .device(.gameMouse(.button(.left, isDown: true)))
        ])
        #expect(phone.store.visibleAsk != nil)
        phone.store.closeFingerStep(after: [click.event])
        #expect(phone.store.visibleAsk == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A new picture takes the frames away, and a closed step keeps its frame [control:client-ask-old-picture]",
        arguments: AppLock.allCases
    )
    func newPictureTakesTheFramesAway(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        let id = try await phone.start("press Save")
        let request = try await phone.receiveStep(id)
        try await waitForCondition { phone.store.isApprovalPanelOpen }
        phone.store.leaveApproval(request.id)
        #expect(phone.store.askTargets.map(\.name) == ["Save"])

        phone.store.ask.pictureRevision = 99
        #expect(phone.store.askTargets.isEmpty)
        try await phone.receive(id, .ended(.forYourFinger(.sample("Delete"), isFoundByAI: false)))
        phone.store.ask.pictureRevision = 99
        #expect(phone.store.visibleAsk == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "While another request is open, the strip keeps Stop [control:client-ask-both-strips]",
        arguments: AppLock.allCases
    )
    func otherRequestKeepsStop(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        _ = try await phone.start("press Save")
        try phone.store.applyApprovalControl(.approvalRequest(.sample()))

        #expect(phone.store.shownKinds == [.approvalAsks, .askRuns])
        let id = try #require(phone.store.ask.id)
        phone.store.applyAskControl(.askState(id: id, .ended(.otherRequestOpen)))
        #expect(phone.store.shownKinds == [.approvalAsks, .askEnded])

        phone.store.ask.state = try .ended(.forYourFinger(.sample("Delete"), isFoundByAI: false))
        phone.store.ask.pictureRevision = phone.store.displayFocusState.activeOutcome?.surfaceRevision
        #expect(phone.store.visibleAsk != nil)
        #expect(phone.store.shownKinds == [.approvalAsks])
        phone.store.ask.state = .ended(.otherRequestOpen)

        let request = try #require(phone.store.approvalCard)
        phone.store.applyApprovalControl(.approvalEnded(id: request.id, .expired))
        phone.store.closeApproval(request.id)
        #expect(phone.store.visibleAsk == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "News of a window shows below Ask, and a step for the finger comes alone [control:client-ask-behind-job]",
        arguments: AppLock.allCases
    )
    func jobHidesNoEndOfAsk(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        _ = try await phone.start("press Save")
        let job = UUID()
        phone.store.jobs.board.follow(job)
        try phone.store.applyJobControl(.jobState(JobState(id: job, app: "Film", title: "", phase: .ended(.finished))))
        for (state, kind) in try [
            (AskState.looking, MessageKind.askRuns),
            (.ended(.nothingFound), .askEnded),
            (.ended(.forYourFinger(.sample("Delete"), isFoundByAI: false)), .fingerStep)
        ] {
            phone.store.ask.state = state
            phone.store.ask.pictureRevision = phone.store.displayFocusState.activeOutcome?.surfaceRevision
            #expect(phone.store.shownKinds == (kind == .fingerStep ? [kind] : [kind, .jobEnded]), "\(state)")
        }
        phone.store.ask = ClientAsk()
        phone.store.ask.problem = "Ask didn’t start, because the check didn’t finish."
        #expect(phone.store.shownKinds == [.askEnded, .jobEnded])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A tap for Stop in the last moment does not close the end of Ask [control:client-ask-rest]",
        arguments: AppLock.allCases
    )
    func firstTapDoesNotCloseTheEnd(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        let id = try await phone.start("press Save")
        phone.store.applyAskControl(.askState(id: id, .ended(.nothingFound)))

        await phone.store.stopAsk()
        #expect(phone.store.visibleAsk?.state == .ended(.nothingFound))
        phone.store.ask.rest = TapRest()
        await phone.store.stopAsk()
        #expect(phone.store.visibleAsk == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "Stop, a lost Session and an answer to an earlier task end quietly [control:client-ask-stop]",
        arguments: AppLock.allCases
    )
    func stopAndLostSession(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        let first = try await phone.start("press Save")
        await phone.store.stopAsk()
        #expect(await phone.requests().last?.request == .stop)
        #expect(phone.store.visibleAsk == nil)
        phone.store.applyAskControl(.askState(id: first, .ended(.nothingFound)))
        #expect(phone.store.visibleAsk == nil)

        let second = try await phone.start("press Save")
        phone.store.applyAskControl(.askState(id: first, .ended(.failed)))
        #expect(phone.store.ask.id == second)
        #expect(phone.store.ask.isRunning)
        await phone.store.disconnect(reason: "test complete")
        #expect(phone.store.ask.state == .ended(.lost))
    }

    @Test(
        "A blocked Mac and a phone with no Session show no Ask [control:client-ask-blocked]",
        arguments: AppLock.allCases
    )
    func blockedMacShowsNoAsk(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        #expect(phone.store.canAsk)
        phone.store.handleIncomingInputBlock(.passwordField)
        #expect(!phone.store.canAsk)
        phone.store.startAsk("press Save")
        #expect(phone.checkCount == 0)
        phone.store.handleIncomingInputBlock(nil)
        await phone.store.disconnect(reason: "test complete")
        #expect(!phone.store.canAsk)
    }
}

@Suite("Panel of Ask on the screen", .serialized)
@MainActor
struct AskPanelTests {
    private static let size = CGSize(width: 402, height: 560)
    private static let keyboardHeight: CGFloat = 320

    @Test("Each choice says its place, and one choice is a question [control:ask-panel-choices]")
    func choicesSayTheirPlace() async throws {
        let targets = try [AskTarget.sample("Next"), .sample("Next", x: 60000)]
        let two = try await panelText(.choose(targets))
        #expect(two.contains("Which One?"), "\(two)")
        #expect(two.contains("Top left") && two.contains("Top right"), "\(two)")

        let one = try await panelText(.choose([targets[0]]))
        #expect(one.contains("Is It This One?") && !one.contains("number"), "\(one)")
    }

    @Test("A step with text says that the text goes after the old text [control:ask-type-note]")
    func typingSaysWhereTheTextGoes() throws {
        for (action, isInWebPage, words) in [
            (AskAction.type("Ana"), false, "after the text that is in the field"),
            (.type("Ana"), true, "field of a web page"),
            (.press, true, "The page chose its name"),
            (.press, false, "once")
        ] {
            let target = try AskTarget(
                name: "Notes",
                kind: .field,
                frame: PictureFrame(x: 0, y: 0, width: 9, height: 9),
                isInWebPage: isInWebPage
            )
            let step = try AskStep(app: "Letter", target: target, action: action, isFoundByAI: false)
            #expect(String(localized: ApprovalSubject.askStep(step).note).contains(words))
        }
    }

    @Test("A text that is too long shows its reason above the keyboard [control:ask-text-reason]")
    func reasonIsAboveTheKeyboard() async throws {
        let store = try store(.needsText(.sample("Search", kind: .field)))
        store.ask.typed = String(repeating: "Water the plants. ", count: 60)
        #expect(store.ask.isTypedTooLong)
        let lines = try await recognizeRenderedLines(
            in: panel(of: store).ignoresSafeArea(),
            size: Self.size,
            style: .light
        )
        let reason = try #require(lines.first { $0.text.contains("too long") })
        let typed = lines.filter { $0.text.contains("Water") }.map(\.midYFromTop)
        let keyboardTop = 1 - Self.keyboardHeight / Self.size.height

        #expect(try reason.midYFromTop < #require(typed.min()), "\(lines)")
        #expect(try #require(typed.max()) < keyboardTop, "\(lines)")
    }

    @Test("Another request shows its strip in the panel [control:ask-panel-request]")
    func otherRequestShowsInThePanel() async throws {
        let text = try await panelText(.choose([.sample("Next")])) { store in
            try store.applyApprovalControl(.approvalRequest(.sample()))
        }
        #expect(text.contains("Review"), "\(text)")
    }

    private func store(_ state: AskState) throws -> WorkspaceStore {
        let store = ApprovalFixture.makeConnectedStore()
        store.ask.id = UUID()
        store.ask.request = "press Next"
        store.ask.state = state
        store.ask.isPanelOpen = true
        return store
    }

    private func panelText(
        _ state: AskState,
        after change: (WorkspaceStore) throws -> Void = { _ in }
    ) async throws -> String {
        let store = try store(state)
        try change(store)
        return try await recognizeRenderedLines(in: panel(of: store), size: Self.size, style: .light)
            .map(\.text).joined(separator: "\n")
    }

    private func panel(of store: WorkspaceStore) -> AskPanelView {
        AskPanelView(store: store, ask: store.ask, coversPicture: false, bottomInset: 0, trailingInset: 0)
    }
}

@Suite("Frame of a step in the picture")
struct AskTargetFrameTests {
    @Test("Numbers stay visible beside dense rows without covering the controls or each other")
    func compactLabels() throws {
        let bounds = CGRect(x: 0, y: 0, width: 310, height: 180)
        let rows = (0 ..< 5).map { CGRect(x: 16, y: 65 + 11 * $0, width: 51, height: 8) }
        let labels = AskBadge.positions(for: rows, in: bounds.size)
        #expect(labels.count == rows.count)
        for index in rows.indices {
            let label = try #require(labels[index])
            #expect(bounds.contains(label))
            #expect(!rows.contains { $0.intersects(label) })
            #expect(!labels.contains { $0.key != index && $0.value.intersects(label) })
        }
        let outside = CGRect(x: -120, y: 76, width: 10, height: 10)
        #expect(AskBadge.positions(for: [outside], in: bounds.size).isEmpty)
    }

    @Test("The frame follows the zoom, and a small or hidden target comes into view [control:ask-frame-place]")
    func frameFollowsTheZoom() {
        var state = PredictedCursorState()
        let container = CGSize(width: 400, height: 250)
        let video = CGSize(width: 1600, height: 1000)
        let button = CGRect(x: 0.5, y: 0.5, width: 0.1, height: 0.1)
        #expect(state.containerRect(of: button, in: container, videoSize: video).isNear(
            CGRect(x: 200, y: 125, width: 40, height: 25)
        ))
        state.showArea(button, in: container, videoSize: video)
        #expect(state.zoomScale == 1)

        let small = CGRect(x: 0.9, y: 0.05, width: 0.02, height: 0.032)
        state.showArea(small, in: container, videoSize: video)
        #expect(state.zoomScale == 2)
        let shown = state.containerRect(of: small, in: container, videoSize: video)
        #expect(CGRect(origin: .zero, size: container).contains(shown))
        #expect(shown.isNear(CGRect(x: 320, y: 25, width: 16, height: 16)))

        state.showArea(CGRect(x: 0.1, y: 0.9, width: 0.1, height: 0.08), in: container, videoSize: video)
        let moved = state.containerRect(
            of: CGRect(x: 0.1, y: 0.9, width: 0.1, height: 0.08), in: container, videoSize: video
        )
        #expect(CGRect(origin: .zero, size: container).insetBy(dx: -0.01, dy: -0.01).contains(moved))
    }
}

private extension CGRect {
    func isNear(_ other: CGRect) -> Bool {
        abs(minX - other.minX) < 0.01 && abs(minY - other.minY) < 0.01
            && abs(width - other.width) < 0.01 && abs(height - other.height) < 0.01
    }
}

enum StepClick: CaseIterable {
    case finger
    case pencil
    case controller

    var event: InputEvent {
        switch self {
        case .finger: .pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5)
        case .pencil: .device(.pencil(.up([])))
        case .controller: .device(.gameMouse(.button(.left, isDown: false)))
        }
    }
}

extension MacSwitchTests {
    @Test(
        "A check for one Mac ends with its Session and starts no Ask on the next Mac [control:client-ask-one-session]",
        arguments: AppLock.allCases
    )
    func checkEndsWithItsSession(lock: AppLock) async throws {
        let gate = BiometricContinuationGate()
        let authenticator = MacUnlockBiometricAuthenticator(
            isPhoneIdiom: { true },
            evaluateBiometrics: { _ in await gate.wait() },
            readBiometricState: { pairedBiometrics }
        )
        let (home, work) = (ScriptedHostUpdateTransport(), ScriptedHostUpdateTransport())
        try await withTwoMacs([home, work], lock: lock.controller, authenticator: authenticator) { rig in
            let store = rig.store
            try await home.enqueueControl(.askReadiness(isOn: true))
            try await waitForClientCondition(label: "Ask on the first Mac") { store.canAsk }
            store.startAsk("press Delete")
            let late = try #require(store.ask.checkTask)
            await store.switchMac(to: rig.work)
            try await rig.waitUntilConnected(to: rig.work)
            try await work.enqueueControl(.askReadiness(isOn: true))
            try await waitForClientCondition(label: "Ask on the next Mac") { store.canAsk }
            #expect(store.ask.checkTask == nil)
            #expect(store.ask.problem?.key == "Ask did not start, because the Mac was not ready. Try again.")

            await gate.resume(with: .authenticated)
            await late.value
            #expect(store.ask.id == nil)
            #expect(await work.sentAsks.isEmpty)

            store.startAsk("press Open")
            await gate.resume(with: .authenticated)
            try await waitForClientCondition(label: "the request") { store.ask.isRunning }
            try await waitForClientCondition(label: "its message") { await !work.sentAsks.isEmpty }
            #expect(try await work.sentAsks.first?.request == .start(AskText("press Open")))
        }
    }
}
