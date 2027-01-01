import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct AskPlanTests {
    @Test("The editor offers the microphone and the strip names the next step [control:ask-plan-screen]")
    func reviewSteps() async throws {
        let store = ApprovalFixture.makeConnectedStore()
        let composer = AskComposer(store: store, onBack: {}, start: { _, _ in })
        func words() async throws -> String {
            try await recognizeRenderedLines(in: composer, style: .light).map(\.text).joined(separator: " ")
        }
        let blocked = try await words()
        #expect(blocked.contains("takes no requests now"), "\(blocked)")
        #expect(!blocked.contains("microphone"), "\(blocked)")

        store.sessionStateMachine = try FixtureSession.agreed()
        store.screenState.isAskOnMac = true
        let page = try await words()
        #expect(page.contains("Ask Vetro"), "\(page)")
        #expect(page.contains("Tap the microphone and speak"), "\(page)")
        let steps = try AskPlan("Turn on Bluetooth then Next Month").steps
        store.ask.id = UUID()
        store.ask.state = .ended(.alreadySet)
        store.ask.remaining = steps.dropFirst()
        let strip = try await recognizeRenderedLines(
            in: AskStripView(store: store, ask: store.ask),
            size: CGSize(width: 390, height: 200),
            style: .light
        ).map(\.text).joined(separator: " ")
        #expect(strip.contains("Next Month"), "\(strip)")
        #expect(strip.contains("Continue"), "\(strip)")
        #expect(strip.contains("Close"), "\(strip)")
    }

    @Test("A task keeps quoted text together and refuses empty or extra steps [control:ask-plan-words]")
    func split() throws {
        let typed = "type “one then two; three” in Search"
        for join in ["then", "DANN", "luego", "puis", "poi", "depois", "然后", "次に", "그다음", ";", "；"] {
            let request = "Today \(join) \(typed) \(join) Next Month"
            #expect(try AskPlan(request).steps.map(\.value) == ["Today", typed, "Next Month"])
        }
        #expect(try AskPlan("type \"A then B\" in Search").steps.count == 1)
        #expect(try AskPlan("press\nSave").steps.map(\.value) == ["press Save"])
        #expect(try AskPlan("a;b;c;d;e").steps.count == 5)
        for invalid in ["", ";a", "b;", "a then then b", "a;;b", "a;b;c;d;e;f", "type “unclosed; B"] {
            #expect(throws: AskPlan.Problem.invalid) { try AskPlan(invalid) }
        }
        #expect(throws: AskPlan.Problem.tooLong) { try AskPlan("a;" + String(repeating: "é", count: 257)) }
    }

    @Test("Spoken words stay in an editable draft until the person starts [control:ask-draft-voice]")
    func voice() async throws {
        let backend = FakeDictationBackend()
        let draft = AskDraft()
        draft.text = "Today"
        draft.start(with: backend, locale: .current) { true }
        try await waitForClientCondition { backend.latestSession != nil }
        let session = try #require(backend.latestSession)
        session.emit(.volatile("then"))
        try await waitForClientCondition { draft.partial == "then" }
        #expect(draft.text == "Today")
        session.emit(.finalized("then Next Month"))
        await draft.stop()
        try await waitForClientCondition { !draft.isRecording }
        #expect(draft.text == "Today then Next Month")
        #expect(draft.partial.isEmpty)
        #expect(session.finishedCount == 1)
        #expect(!backend.isLastStartAuthorized)
    }

    @Test("A phone never reopens a stopped microphone and drops speech on permission loss", arguments: [
        DictationCancellationReason.permissionLost, .audioUnavailable
    ])
    func interruptedVoice(_ reason: DictationCancellationReason) async throws {
        let backend = FakeDictationBackend()
        let draft = AskDraft()
        let typed = "Open Calendar"
        draft.text = typed
        draft.start(with: backend, locale: Locale(identifier: "en-GB")) { true }
        try await waitForClientCondition { draft.phase == .listening }
        let session = try #require(backend.latestSession)
        session.emit(.finalized("then click Today"))
        session.emit(.volatile("and"))
        try await waitForClientCondition { draft.partial == "and" }
        session.emit(.interrupted(reason))
        try await waitForClientCondition { !draft.isRecording }
        #expect(draft.text == (reason == .permissionLost ? typed : "Open Calendar then click Today"))
        #expect(draft.partial.isEmpty && draft.problem != nil)
        #expect(backend.totalStarts == 1 && session.cancelledCount == 1)
    }

    @Test("A cancelled or refused recording does not open the microphone [control:ask-draft-cancel]")
    func cancelVoice() async throws {
        let backend = FakeDictationBackend()
        let draft = AskDraft()
        backend.setPermission(.microphoneDenied)
        draft.start(with: backend, locale: .current) { true }
        try await waitForClientCondition { !draft.isRecording }
        #expect(draft.problem != nil)
        backend.setPermission(.granted)
        backend.suspendNextStartDuringPreparation()
        draft.start(with: backend, locale: .current) { true }
        await backend.waitUntilPreparationEntered()
        draft.cancel()
        backend.resumePreparation()
        #expect(!backend.isLastStartAuthorized)
        #expect(backend.openedMicrophoneCount == 0)
        #expect(draft.text.isEmpty)
    }
}

extension ClientBiometricUnlockTests {
    @Test("Each step needs its own check and approval [control:client-ask-continue]", arguments: AppLock.allCases)
    func approveOneStepAtATime(lock: AppLock) async throws {
        let phone = try await askPhone(lock)
        let store = phone.store
        store.setMacActionBiometricPolicy(.everyAction)
        let id = try await phone.start("Save then Next Month")
        let request = try await phone.receiveStep(id)
        try await waitForClientCondition { store.isApprovalPanelOpen }
        store.approvalPanelAppeared(at: .now - .seconds(1))
        store.approvalEndWasSeen(request.id)
        store.approve(request.id)
        try await phone.finishStepCheck(.authenticated)
        try await waitForCondition { await phone.answers().count == 1 }
        store.applyApprovalControl(.approvalEnded(id: request.id, .done))
        store.closeApproval(request.id)
        store.applyAskControl(.askState(id: id, .ended(.done)))
        #expect(store.visibleAsk?.nextStep?.value == "Next Month")
        store.continueAsk(after: id)
        #expect(store.ask.checkTask == nil)
        store.ask.rest = TapRest()
        store.continueAsk(after: UUID())
        #expect(store.ask.checkTask == nil)
        store.continueAsk(after: id)
        store.continueAsk(after: id)
        #expect(try await phone.requests().filter { $0.request != .alive }.map(\.request) == [.start(AskText("Save"))])
        try await phone.finishCheck(.authenticated)
        let next = try #require(store.ask.id)
        #expect(next != id)
        #expect(phone.checkCount == 3)
        try await waitForCondition { await phone.requests().contains { $0.id == next } }
        #expect(try await phone.requests().first { $0.id == next }?.request == .start(AskText("Next Month")))
        store.applyAskControl(.askState(id: id, .ended(.stopped)))
        #expect(store.ask.isRunning)
        #expect(await phone.answers().count == 1)
        await store.disconnect(reason: "test complete")
    }

    @Test("An unconfirmed result or a block discards the rest of the task [control:client-ask-discard]")
    func discardPlan() async throws {
        let phone = try await askPhone()
        let store = phone.store
        for end in [AskEnd.done, .denied, .stopped, .failed, .changed, .unconfirmed] {
            let id = try await phone.start("Preview then Search")
            store.applyAskControl(.askState(id: id, .ended(end)))
            #expect(store.ask.remaining.isEmpty)
            #expect(store.ask.nextStep == nil)
        }
        let id = try await phone.start("Turn on Bluetooth then Search")
        store.applyAskControl(.askState(id: id, .ended(.alreadySet)))
        #expect(store.ask.nextStep?.value == "Search")
        store.handleIncomingInputBlock(.passwordField)
        store.handleIncomingInputBlock(nil)
        #expect(store.ask.nextStep == nil)
        store.continueAsk(after: id)
        #expect(store.ask.checkTask == nil)
        let changed = try await phone.start("Turn on Bluetooth then Search")
        store.applyAskControl(.askState(id: changed, .ended(.alreadySet)))
        #expect(store.ask.nextStep != nil)
        let display = try DisplaySurfaceInfo(
            displayID: 77, isVirtual: true, aspect: .viewport, width: 600, height: 1300, scaleFactor: 2
        )
        try store.applySurfaceChanged(SurfaceOutcome(
            requestID: nil,
            surfaceRevision: (store.askContext.revision ?? 0) + 1,
            surface: .display(display)
        ))
        #expect(store.ask.remaining.isEmpty)
        #expect(store.visibleAsk == nil)
        let last = try await phone.start("Turn on Bluetooth then Search")
        store.applyAskControl(.askState(id: last, .ended(.alreadySet)))
        await store.disconnect(reason: "test complete")
        #expect(store.ask.remaining.isEmpty)
        #expect(store.visibleAsk == nil)
    }
}
