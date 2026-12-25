import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Synchronization
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    @Test("Ask starts only after a match, and the phone then gives signs [control:client-ask-start]")
    func askStartsAfterAMatch() async throws {
        let phone = try await askPhone()
        phone.store.startAsk("press Save")
        phone.store.startAsk("press Save")
        #expect(await phone.requests().isEmpty)
        await phone.gate.resume(with: .failed)
        try await waitForCondition { phone.store.ask.problem != nil }
        #expect(await phone.requests().isEmpty)

        phone.store.startAsk("press Save")
        await phone.gate.resume(with: .authenticated)
        try await waitForCondition { await phone.requests().contains { $0.request == .alive } }
        #expect(try await phone.requests().first?.request == .start(AskText("press Save")))
        #expect(await phone.requests().filter { $0.request != .alive }.count == 1)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("The step opens by itself, and Do It needs no second check for 2 minutes [control:client-ask-do-it]")
    func doItNeedsNoSecondCheck() async throws {
        let phone = try await askPhone()
        let id = try await phone.start("press Save")
        let first = try await phone.receiveStep(id)
        try await waitForCondition { phone.store.isApprovalPanelOpen }
        #expect(phone.store.askTargets.map(\.name) == ["Save"])
        phone.store.approve(first.id)
        #expect(await phone.answers().isEmpty)

        phone.store.approvalPanelAppeared(at: .now - .seconds(1))
        phone.store.approve(first.id)
        try await waitForCondition { await phone.answers().count == 1 }
        #expect(await phone.answers().first?.decision == .approved)
        #expect(phone.checkCount == 1)

        try await phone.transport.enqueueControl(.approvalEnded(id: first.id, .expired))
        try await waitForCondition { phone.store.approvalCard?.phase == .ended(.expired) }
        phone.store.closeApproval(first.id)
        phone.store.ask.checkedAt = .now - .seconds(120)
        let second = try await phone.receiveStep(id)
        try await waitForCondition { phone.store.isApprovalPanelOpen }
        phone.store.approvalPanelAppeared(at: .now - .seconds(1))
        phone.store.approve(second.id)
        try await waitForCondition { phone.checkCount == 2 }
        #expect(await phone.answers().count == 1)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A choice and a text go to the Mac one time [control:client-ask-choose]")
    func choiceAndTextGoOnce() async throws {
        let phone = try await askPhone()
        let id = try await phone.start("Next")
        let targets = try [AskTarget.sample("Next"), AskTarget.sample("Next", x: 9000)]
        try await phone.receive(id, .choose(targets))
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
        phone.store.ask.typed = "Oat milk"
        await phone.store.sendAskTyped()
        await phone.store.sendAskTyped()

        #expect(await phone.requests().map(\.request).filter { $0 != .alive }.dropFirst() == [
            .choose(1),
            .text("Oat milk")
        ])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A step for the finger leaves the picture free and goes away after the click [control:client-ask-finger]")
    func fingerStepLeavesThePictureFree() async throws {
        let phone = try await askPhone()
        let id = try await phone.start("press Delete")
        let target = try AskTarget.sample("Delete")
        try await phone.receive(id, .ended(.forYourFinger(target, isFoundByAI: true)))

        #expect(!phone.store.isAskPanelOpen)
        #expect(phone.store.askTargets == [target])
        let picture = CGSize(width: 402, height: 226)
        #expect(phone.store.isAnswerStripLow(on: picture, above: picture.height))
        #expect(!phone.store.isAnswerStripLow(on: picture, above: 40))
        let below = try AskTarget.sample("Delete", y: 50000)
        phone.store.ask.state = .ended(.forYourFinger(below, isFoundByAI: true))
        #expect(!phone.store.isAnswerStripLow(on: picture, above: picture.height))
        phone.store.closeFingerStep(after: [.pointerMove(normalizedX: 0.5, normalizedY: 0.5)])
        #expect(phone.store.visibleAsk != nil)
        phone.store.closeFingerStep(after: [
            .pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5)
        ])
        #expect(phone.store.visibleAsk == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A new picture takes the frames away, and a closed step keeps its frame [control:client-ask-old-picture]")
    func newPictureTakesTheFramesAway() async throws {
        let phone = try await askPhone()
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

    @Test("While another request is open, the strip keeps Stop [control:client-ask-both-strips]")
    func otherRequestKeepsStop() async throws {
        let phone = try await askPhone()
        _ = try await phone.start("press Save")
        try phone.store.applyApprovalControl(.approvalRequest(.sample()))

        #expect(phone.store.answerStrip?.ask?.isRunning == true)
        let id = try #require(phone.store.ask.id)
        phone.store.applyAskControl(.askState(id: id, .ended(.otherRequestOpen)))
        #expect(phone.store.answerStrip?.ask?.state == .ended(.otherRequestOpen))

        phone.store.ask.state = try .ended(.forYourFinger(.sample("Delete"), isFoundByAI: false))
        phone.store.ask.pictureRevision = phone.store.displayFocusState.activeOutcome?.surfaceRevision
        #expect(phone.store.visibleAsk != nil)
        #expect(phone.store.answerStrip?.ask == nil)
        phone.store.ask.state = .ended(.otherRequestOpen)

        let request = try #require(phone.store.approvalCard)
        phone.store.applyApprovalControl(.approvalEnded(id: request.id, .expired))
        phone.store.closeApproval(request.id)
        #expect(phone.store.visibleAsk == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "News of a window hide no end of Ask, and a step for the finger comes alone [control:client-ask-behind-job]"
    )
    func jobHidesNoEndOfAsk() async throws {
        let phone = try await askPhone()
        let id = try await phone.start("press Save")
        let job = UUID()
        phone.store.jobs.board.follow(job)
        try phone.store.applyJobControl(.jobState(JobState(id: job, app: "Film", title: "", phase: .ended(.finished))))
        for (state, showsJob) in try [
            (AskState.looking, true),
            (.ended(.nothingFound), true),
            (.ended(.forYourFinger(.sample("Delete"), isFoundByAI: false)), false)
        ] {
            phone.store.ask.state = state
            phone.store.ask.pictureRevision = phone.store.displayFocusState.activeOutcome?.surfaceRevision
            #expect(phone.store.answerStrip?.ask?.id == id, "\(state)")
            #expect(phone.store.answerStrip?.hasJob == showsJob, "\(state)")
        }
        phone.store.ask = ClientAsk()
        phone.store.ask.problem = "Ask did not start, because the check did not finish."
        #expect(phone.store.answerStrip?.ask?.problem != nil)
        #expect(phone.store.answerStrip?.hasJob == true)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A tap for Stop in the last moment does not close the end of Ask [control:client-ask-rest]")
    func firstTapDoesNotCloseTheEnd() async throws {
        let phone = try await askPhone()
        let id = try await phone.start("press Save")
        try await phone.receive(id, .ended(.nothingFound))

        await phone.store.stopAsk()
        #expect(phone.store.visibleAsk?.state == .ended(.nothingFound))
        phone.store.ask.rest = TapRest()
        await phone.store.stopAsk()
        #expect(phone.store.visibleAsk == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("Stop, a lost Session and an answer to an earlier task end quietly [control:client-ask-stop]")
    func stopAndLostSession() async throws {
        let phone = try await askPhone()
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

    @Test("A blocked Mac and a phone with no Session show no Ask [control:client-ask-blocked]")
    func blockedMacShowsNoAsk() async throws {
        let phone = try await askPhone()
        #expect(phone.store.canAsk)
        phone.store.handleIncomingInputBlock(.passwordField)
        #expect(!phone.store.canAsk)
        phone.store.startAsk("press Save")
        #expect(phone.checkCount == 0)
        phone.store.handleIncomingInputBlock(nil)
        await phone.store.disconnect(reason: "test complete")
        #expect(!phone.store.canAsk)
    }

    private func askPhone() async throws -> AskPhone {
        let gate = BiometricContinuationGate()
        let counter = CheckCount()
        let (store, transport) = try await makeConnectedStore(
            authenticator: MacUnlockBiometricAuthenticator(
                isPhoneIdiom: { true },
                evaluateBiometrics: { _ in
                    counter.value.withLock { $0 += 1 }
                    return await gate.wait()
                },
                readBiometricState: { pairedBiometrics }
            ),
            biometricState: pairedBiometrics
        )
        return AskPhone(store: store, transport: transport, gate: gate, counter: counter)
    }
}

@Suite("Panel of Ask on the screen", .serialized)
@MainActor
struct AskPanelTests {
    @Test("Each choice says its place, and one choice is a question [control:ask-panel-choices]")
    func choicesSayTheirPlace() async throws {
        let targets = try [AskTarget.sample("Next"), .sample("Next", x: 60000)]
        let two = try await panelText(.choose(targets))
        #expect(two.contains("Which One?"), "\(two)")
        #expect(two.contains("Button · Top left") && two.contains("Button · Top right"), "\(two)")

        let one = try await panelText(.choose([targets[0]]))
        #expect(one.contains("Is It This One?") && !one.contains("number"), "\(one)")
    }

    @Test("A step with text says that the text goes after the old text [control:ask-type-note]")
    func typingSaysWhereTheTextGoes() throws {
        for (action, isInWebPage, words) in [
            (AskAction.type("Ana"), false, "after the text that is in the field"),
            (.type("Ana"), true, "field of a web page"),
            (.press, true, "The page chose its name"),
            (.press, false, "one time")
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
        return try await recognizeRenderedLines(
            in: AskPanelView(store: store, ask: store.ask, coversPicture: false, bottomInset: 0, trailingInset: 0),
            size: CGSize(width: 402, height: 560),
            style: .light
        ).map(\.text).joined(separator: "\n")
    }
}

@Suite("Frame of a step in the picture")
struct AskTargetFrameTests {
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

private extension AnswerStrip {
    var hasJob: Bool {
        if case .job = self { true } else { false }
    }
}

private extension CGRect {
    func isNear(_ other: CGRect) -> Bool {
        abs(minX - other.minX) < 0.01 && abs(minY - other.minY) < 0.01
            && abs(width - other.width) < 0.01 && abs(height - other.height) < 0.01
    }
}

private final class CheckCount: Sendable {
    let value = Mutex(0)
}

private struct SentAsk {
    let id: UUID
    let request: AskRequest
}

private struct AskPhone {
    let store: WorkspaceStore
    let transport: ScriptedHostUpdateTransport
    let gate: BiometricContinuationGate
    let counter: CheckCount

    var checkCount: Int {
        counter.value.withLock { $0 }
    }

    func requests() async -> [SentAsk] {
        await transport.sentControlMessages.compactMap {
            if case let .askRequest(id, request) = $0 { SentAsk(id: id, request: request) } else { nil }
        }
    }

    func answers() async -> [ApprovalAnswer] {
        await transport.sentControlMessages.compactMap {
            if case let .approvalAnswer(answer) = $0 { answer } else { nil }
        }
    }

    @MainActor
    func start(_ words: String) async throws -> UUID {
        store.startAsk(words)
        await gate.resume(with: .authenticated)
        for _ in 0 ..< 200 where store.ask.id == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(store.ask.id)
    }

    @MainActor
    func receive(_ id: UUID, _ state: AskState) async throws {
        try await transport.enqueueControl(.askState(id: id, state))
        for _ in 0 ..< 200 where store.ask.state != state {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.ask.state == state)
    }

    @MainActor
    func receiveStep(_ id: UUID) async throws -> ApprovalRequest {
        try await receive(id, .proposed)
        let step = try AskStep(app: "Letter", target: .sample("Save"), action: .press, isFoundByAI: false)
        let request = try ApprovalRequest.sample(subject: .askStep(step))
        try await transport.enqueueControl(.approvalRequest(request))
        return request
    }
}

private extension AskTarget {
    static func sample(
        _ name: String,
        x: UInt16 = 6000,
        y: UInt16 = 6000,
        kind: AskTargetKind = .button
    ) throws -> Self {
        try Self(
            name: name,
            kind: kind,
            frame: PictureFrame(x: x, y: y, width: 3000, height: 1500),
            isInWebPage: false
        )
    }
}
