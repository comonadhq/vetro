import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

extension DirectPictureTouchTests {
    enum WindowCheckCase: CaseIterable {
        case approve, cancel, changed, hidden, background, close, secondTap, newSurface
    }

    @Test(
        "Confirm only the button that was visible at the start of the biometric check",
        arguments: WindowCheckCase.allCases
    )
    func confirmWindowButton(example: WindowCheckCase) async throws {
        let gate = BiometricContinuationGate()
        let auth = MacUnlockBiometricAuthenticator(
            evaluateBiometrics: { _ in await gate.wait() },
            readBiometricState: { pairedBiometrics }
        )
        let phone = try await JobPhone(makeConnectedStore(windowCheck: auth))
        let store = phone.store
        defer { Task { await store.disconnect(reason: "test complete") } }
        let preferences = InMemoryClientPreferenceBackend()
        store.jobs.confirmation = WindowButtonConfirmation(preferences: preferences)
        #expect(!store.jobs.confirmation.isOn)
        store.setWindowConfirmation(true)
        #expect(WindowButtonConfirmation(preferences: preferences).isOn)
        let dialog = try await phone.openQuestion()
        store.jobPanelAppeared(at: .now - .seconds(1))
        let tap = Task { await store.answerJob(.press(button: 1), to: dialog.id) }
        try await waitForClientCondition { store.isCheckingWindowButton }
        #expect(await phone.answers().isEmpty)
        switch example {
        case .approve, .cancel: break
        case .secondTap: await store.answerJob(.press(button: 0), to: dialog.id)
        case .changed: try phone.receive(#require(store.jobs.board.followedID), .asks(.sample("Save it?")))
        case .hidden:
            store.handleIncomingMacPrompt(.permission)
            #expect(!store.isJobPanelOpen)
            store.handleIncomingMacPrompt(nil)
            #expect(store.isJobPanelOpen)
        case .background: await store.handleScenePhaseChange(.background)
        case .close: store.leaveJobQuestion()
        case .newSurface:
            let display = try DisplaySurfaceInfo(
                displayID: 77, isVirtual: true, aspect: .viewport, width: 600, height: 1300, scaleFactor: 2
            )
            try store.applySurfaceChanged(SurfaceOutcome(
                requestID: nil,
                surfaceRevision: 23,
                surface: .display(display)
            ))
        }
        await gate.resume(with: example == .cancel ? .cancelled : .authenticated)
        await tap.value
        #expect(!store.isCheckingWindowButton)
        let sends = example == .approve || example == .secondTap
        #expect(await phone.answers().map(\.action) == (sends ? [.press(button: 1)] : []))
    }

    @Test("A protected question and a changed pairing never start a button check")
    func protectedQuestionHasNoRemoteConfirmation() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        phone.store.jobs.confirmation = WindowButtonConfirmation(preferences: InMemoryClientPreferenceBackend())
        phone.store.setWindowConfirmation(true)
        let id = try await phone.follow()
        for dialog in try [JobDialog.sample(choices: .openOnly(.protectedApp)), JobDialog.sample()] {
            try phone.receive(id, .asks(dialog))
            phone.store.openJobQuestion()
            phone.store.jobPanelAppeared(at: .now - .seconds(1))
            await phone.store.answerJob(.press(button: 0), to: dialog.id)
            #expect(!phone.store.isCheckingWindowButton)
            #expect(await phone.answers().isEmpty)
        }
    }

    @Test("A permission prompt pauses only the question panel and keeps follow management and lost-job notices")
    func permissionPromptPreservesJobBoard() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        let store = phone.store
        _ = try await phone.openQuestion()
        #expect(store.isJobPanelOpen)
        store.handleIncomingMacPrompt(.permission)
        #expect(store.jobBoard != nil && store.jobBoard?.isOver == false)
        #expect(!store.isJobPanelOpen)
        store.openJobQuestion()
        #expect(!store.isJobPanelOpen)
        await store.disconnect(reason: "lost")
        #expect(store.jobBoard?.isOver == true)
    }

    @Test("Follow asks the Mac one time, and only the followed job shows [control:client-job-follow]")
    func followShowsOneJob() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }

        await phone.store.followFrontWindow()
        let id = try #require(await phone.requests().compactMap(\.followedID).first)
        #expect(await phone.requests() == [.follow(id: id)])

        try phone.receive(UUID(), .running(.percent(3)))
        #expect(phone.store.jobBoard == nil)
        try phone.receive(id, .running(.percent(40)))
        #expect(phone.store.jobBoard?.detail(on: "Mac") == "Garden · 40%")
        #expect(!phone.store.hasJobNews)

        await phone.store.stopFollowing()
        #expect(phone.store.jobBoard == nil)
        #expect(await phone.requests().last == .stop(id: id))
    }

    @Test("Two taps on one button send one answer, and the panel takes no key of the Mac [control:client-job-once]")
    func twoTapsSendOneAnswer() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let id = try await phone.follow()
        let dialog = try JobDialog.sample()
        try phone.receive(id, .asks(dialog))

        await phone.store.answerJob(.press(button: 0), to: dialog.id)
        phone.store.openJobQuestion()
        await phone.store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.answers().isEmpty)
        #expect(!phone.store.isWorkspaceFocused)

        phone.store.jobPanelAppeared(at: .now - .seconds(1))
        await phone.store.answerJob(.press(button: 1), to: dialog.id)
        await phone.store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.answers().map(\.action) == [.press(button: 1)])

        phone.store.applyJobControl(.jobAnswerResult(dialogID: dialog.id, .done))
        #expect(!phone.store.isJobPanelOpen)
    }

    @Test("A question that changes under the finger waits again and says so [control:client-job-changed]")
    func changedQuestionWaitsAgain() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let id = try await phone.follow()
        let first = try JobDialog.sample()
        let second = try JobDialog.sample("Erase the disk?")
        try phone.receive(id, .asks(first))
        phone.store.openJobQuestion()
        phone.store.jobPanelAppeared(at: .now - .seconds(1))

        try phone.receive(id, .asks(second))
        #expect(phone.store.jobs.hasChanged)
        await phone.store.answerJob(.press(button: 0), to: second.id)
        phone.store.jobPanelAppeared(at: .now - .seconds(1))
        await phone.store.answerJob(.press(button: 0), to: first.id)
        #expect(await phone.answers().isEmpty)

        try phone.receive(id, .running(.working))
        #expect(!phone.store.isJobPanelOpen)
        try phone.receive(id, .asks(first))
        #expect(!phone.store.isJobPanelOpen)
    }

    @Test("Buttons that come back under the finger wait again [control:client-job-buttons-back]")
    func buttonsThatComeBackWait() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let id = try await phone.follow()
        let dialog = try JobDialog.sample()
        try phone.receive(id, .asks(JobDialog(id: dialog.id, title: "", message: "", choices: .openOnly(.notShown))))
        phone.store.openJobQuestion()
        phone.store.jobPanelAppeared(at: .now - .seconds(1))

        try phone.receive(id, .asks(dialog))
        await phone.store.answerJob(.press(button: 1), to: dialog.id)

        #expect(phone.store.jobs.hasChanged)
        #expect(await phone.answers().isEmpty)
    }

    @Test("An answer carries the last number of the Mac, and no number means no answer [control:client-job-sign]")
    func answerCarriesTheLastNumber() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let id = try await phone.follow()
        let dialog = try JobDialog.sample()
        try phone.receive(id, .asks(dialog), sign: nil)
        phone.store.openJobQuestion()
        phone.store.jobPanelAppeared(at: .now - .seconds(1))

        await phone.store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.answers().isEmpty)
        #expect(phone.store.jobs.board.result == .notReady)

        for number in [UInt64(5), 6] {
            phone.store.applyJobControl(.jobSign(dialogID: dialog.id, number: number))
        }
        phone.store.jobPanelAppeared(at: .now - .seconds(1))
        await phone.store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.answers().map(\.sign) == [6])
    }

    @Test("A request that arrives over an open question starts its rest again [control:client-message-panel-rest]")
    func arrivalRestsTheOpenQuestion() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let dialog = try await phone.openQuestion()
        let request = try ApprovalRequest.sample()

        for change in [ControlMessage.approvalRequest(request), .approvalEnded(id: request.id, .withdrawn)] {
            phone.store.jobPanelAppeared(at: .now - .seconds(1))
            let content = phone.store.panelContent
            phone.store.applyApprovalControl(change)
            await phone.store.answerJob(.press(button: 0), to: dialog.id)
            #expect(await phone.answers().isEmpty)
            #expect(phone.store.panelContent != content)
        }
        phone.store.jobPanelAppeared(at: .now - .seconds(1))
        await phone.store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.answers().count == 1)
    }

    @Test("A new line above the answers starts their rest again and says why [control:client-message-panel-line]")
    func newLineRestsTheAnswers() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let store = phone.store
        let dialog = try await phone.openQuestion()
        store.jobs.hasChanged = true

        store.displayFocusState.pendingRequestID = UUID()
        store.jobPanelAppeared(at: .now - .seconds(1))
        let content = store.panelContent
        await store.answerJob(.press(button: 0), to: dialog.id)
        #expect(store.jobs.board.result == .notReady && !store.jobs.hasChanged)
        #expect(store.panelContent != content)
        store.displayFocusState.pendingRequestID = nil
        await store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.answers().isEmpty)

        store.jobPanelAppeared(at: .now - .seconds(1))
        await store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.answers().count == 1)
        store.applyJobControl(.jobAnswerResult(dialogID: dialog.id, .notReady))
        await store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.answers().count == 1)
    }

    @Test("An answered question is over for the eye and for VoiceOver [control:client-message-answered]")
    func answeredQuestionIsNotSpokenAgain() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let place = MessagePlace.workspace(isCovered: false, showsGuide: false)
        let id = try await phone.follow()
        let dialog = try JobDialog.sample()
        try phone.receive(id, .asks(dialog))
        #expect(phone.store.takeWords(in: place)?.contains("Film asks") == true)
        phone.store.openJobQuestion()
        phone.store.jobPanelAppeared(at: .now - .seconds(1))
        await phone.store.answerJob(.press(button: 0), to: dialog.id)
        phone.store.applyJobControl(.jobAnswerResult(dialogID: dialog.id, .done))

        #expect(phone.store.shownKinds == [.jobRuns])
        #expect(phone.store.takeWords(in: place) == nil)
        #expect(String(localized: phone.store.jobs.board.headline) == "Following Film")
        #expect(phone.store.jobs.board.detail(on: "Mac") == "Garden")
    }

    @Test("With no reply, the phone sends no second answer and says so [control:client-job-late]")
    func lateReplyKeepsTheAnswer() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let id = try await phone.follow()
        let dialog = try JobDialog.sample()
        try phone.receive(id, .asks(dialog))
        phone.store.openJobQuestion()
        phone.store.jobPanelAppeared(at: .now - .seconds(1))
        phone.store.jobs.answerLimit = .milliseconds(1)

        await phone.store.answerJob(.press(button: 0), to: dialog.id)
        try await waitForClientCondition(timeout: .seconds(20)) { phone.store.jobs.board.isLate }
        await phone.store.answerJob(.press(button: 1), to: dialog.id)
        #expect(await phone.answers().map(\.action) == [.press(button: 0)])

        phone.store.applyJobControl(.jobAnswerResult(dialogID: dialog.id, .done))
        #expect(!phone.store.isJobPanelOpen)
        #expect(!phone.store.hasJobNews)
    }

    @Test("When the Mac does not answer, the phone also stops the looks of the Mac [control:client-job-no-answer]")
    func noAnswerStopsTheMac() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        phone.store.jobs.answerLimit = .milliseconds(1)

        let id = try await phone.follow()
        try await waitForClientCondition(timeout: .seconds(20)) { phone.store.jobBoard?.isOver == true }

        try await waitForClientCondition(timeout: .seconds(20)) { await phone.requests().count >= 2 }
        #expect(await phone.requests() == [.follow(id: id), .stop(id: id)])
    }

    @Test("The end of a job stays while the phone connects again [control:client-job-reconnect]")
    func endStaysDuringTheReconnect() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let id = try await phone.follow()
        try phone.receive(id, .ended(.finished))
        #expect(phone.store.shownKinds == [.jobEnded])

        phone.store.failoverStatus = .waitingForNetwork(hostName: "Mac")
        #expect(phone.store.shownKinds == [.jobEnded])
        phone.store.failoverStatus = .idle
    }

    @Test("A tap for Stop in the last moment does not close the end of a job [control:client-job-rest]")
    func firstTapDoesNotCloseTheEnd() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        defer { Task { await phone.store.disconnect(reason: "test complete") } }
        let id = try await phone.follow()
        try phone.receive(id, .running(.percent(40)))
        #expect(phone.store.jobs.resultRest == TapRest())
        try phone.receive(id, .ended(.finished))

        phone.store.finishJob()
        #expect(phone.store.hasJobNews)
        phone.store.jobs.resultRest = TapRest()
        phone.store.finishJob()
        #expect(!phone.store.hasJobNews)
    }

    @Test("A lost Session says that Vetro stopped following [control:client-job-lost]")
    func lostSessionStopsFollowing() async throws {
        let phone = try await JobPhone(makeConnectedStore())
        let id = try await phone.follow()
        try phone.receive(id, .running(.percent(40)))

        await phone.store.disconnect(reason: "test complete")

        #expect(phone.store.jobBoard?.isLost == true)
        #expect(phone.store.jobBoard?.headline.key == "Vetro Stopped Following")
        phone.store.closeJob()
        #expect(!phone.store.hasJobNews)
    }
}

@Suite("Question of a followed job on the screen", .serialized)
@MainActor
struct JobPanelTests {
    @Test("The panel shows the question and each real button [control:job-panel-buttons]")
    func panelShowsTheRealButtons() async throws {
        let text = try await panelText(.buttons([
            DialogButton(title: "Replace", isEnabled: true), DialogButton(title: "Keep Both", isEnabled: true)
        ]))

        for part in ["Film asks", "Replace the file?", "The old file goes away.", "Keep Both"] {
            #expect(text.contains(part), "\(text)")
        }
        #expect(!text.contains("Open on the Mac"), "\(text)")
    }

    @Test(
        "A question with no offered button shows its reason and Open [control:job-panel-open]",
        arguments: DialogOpenReason.allCases
    )
    func panelShowsOnlyOpen(reason: DialogOpenReason) async throws {
        let text = try await panelText(.openOnly(reason))

        #expect(text.contains("Open on the Mac"), "\(text)")
        let words = String(localized: reason.line).split(separator: " ").prefix(3).joined(separator: " ")
        #expect(text.contains(words), "\(text)")
    }

    @Test("At the largest text, the end of a job shows its full sentence [control:job-end-large-text]")
    func endShowsItsFullSentence() async throws {
        let store = ApprovalFixture.makeConnectedStore()
        store.jobs.macName = "Studio Mac"
        var board = JobBoard()
        let id = UUID()
        board.follow(id)
        try board.receive(JobState(id: id, app: "Film", title: "Garden Tour", phase: .ended(.finished)))
        let text = try await recognizeRenderedLines(
            in: JobStripView(store: store, board: board).environment(\.dynamicTypeSize, .accessibility5),
            size: CGSize(width: 402, height: 320),
            style: .light
        ).map(\.text).joined(separator: " ")
        #expect(text.contains("the result."), "\(text)")
    }

    @Test("No answer that pressed nothing says that it did [control:job-answer-words]")
    func answersSayWhatHappened() {
        func line(_ result: JobAnswerResult) -> String? {
            result.line { $0.nextStep(lockedMac: .unlockHere) }
        }
        #expect(line(.done) == nil)
        for result in [JobAnswerResult.dialogChanged, .buttonOff, .notReady] {
            #expect(line(result)?.hasSuffix("Nothing was pressed.") == true)
        }
        #expect(line(.unconfirmed)?.contains("Nothing was pressed") == false)
        #expect(line(.inputBlocked(.passwordField))?.hasPrefix("A password field is open") == true)
    }

    @Test("An approval shows above a question that covers the picture [control:job-panel-approval]")
    func approvalShowsAboveTheQuestion() async throws {
        let text = try await panelText(.openOnly(.needsMore)) { store in
            try store.applyApprovalControl(.approvalRequest(.sample()))
        }

        #expect(text.contains("Review"), "\(text)")
        #expect(text.contains("Open on the Mac"), "\(text)")
    }

    private func panelText(
        _ choices: DialogChoices,
        after change: (WorkspaceStore) throws -> Void = { _ in }
    ) async throws -> String {
        let store = ApprovalFixture.makeConnectedStore()
        try change(store)
        let id = UUID()
        store.jobs.board.follow(id)
        try store.applyJobControl(.jobState(.sample(id, .asks(.sample(choices: choices)))))
        store.openJobQuestion()
        let board = try #require(store.jobBoard)
        let dialog = try #require(board.dialog)
        return try await recognizeRenderedLines(
            in: JobPanelView(
                store: store,
                board: board,
                dialog: dialog,
                coversPicture: true,
                bottomInset: 0,
                trailingInset: 0
            ),
            size: CGSize(width: 402, height: 560),
            style: .light
        ).map(\.text).joined(separator: "\n")
    }
}

@MainActor
private struct JobPhone {
    let store: WorkspaceStore
    let transport: GatedOrderTransport

    init(_ parts: (WorkspaceStore, GatedOrderTransport)) {
        (store, transport) = parts
    }

    func requests() async -> [JobRequest] {
        await transport.sentControl.compactMap { if case let .jobRequest(request) = $0 { request } else { nil } }
    }

    func answers() async -> [JobAnswer] {
        await requests().compactMap { if case let .answer(answer) = $0 { answer } else { nil } }
    }

    func follow() async throws -> UUID {
        await store.followFrontWindow()
        return try #require(await requests().compactMap(\.followedID).last)
    }

    func openQuestion() async throws -> JobDialog {
        let dialog = try JobDialog.sample()
        try await receive(follow(), .asks(dialog))
        store.openJobQuestion()
        return dialog
    }

    func receive(_ id: UUID, _ phase: JobPhase, sign: UInt64? = 1) throws {
        try store.applyJobControl(.jobState(.sample(id, phase)))
        if case let .asks(dialog) = phase, let sign {
            store.applyJobControl(.jobSign(dialogID: dialog.id, number: sign))
        }
    }
}

private extension JobRequest {
    var followedID: UUID? {
        if case let .follow(id) = self { id } else { nil }
    }
}

private extension JobState {
    static func sample(_ id: UUID, _ phase: JobPhase) throws -> Self {
        try Self(id: id, app: "Film", title: "Garden", phase: phase)
    }
}

private extension JobDialog {
    static func sample(_ title: String = "Replace the file?", choices: DialogChoices? = nil) throws -> Self {
        let buttons = try DialogChoices.buttons([
            DialogButton(title: "Replace", isEnabled: true), DialogButton(title: "Keep Both", isEnabled: true)
        ])
        return try Self(id: UUID(), title: title, message: "The old file goes away.", choices: choices ?? buttons)
    }
}
