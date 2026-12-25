import CoreGraphics
import CoreProtocol
import Foundation
import SwiftUI
import Testing
import TransportCore
import UIKit
@testable import VetroClient

@Suite("One rule orders all messages of the phone")
struct MessagePlanTests {
    private static let order: [MessageKind] = [
        .approvalAsks, .fingerStep, .jobAsks, .approvalWaits, .askRuns, .unlockNotice, .unlock, .inputBlock,
        .macPrompt, .passwordField, .surfaceNotice, .approvalResult, .askEnded, .jobEnded, .menuNotice,
        .fileTransfer, .dictation, .clipboard, .power, .hostUpdate, .jobRuns, .guide
    ]
    private static let questions: Set<MessageKind> = [.approvalAsks, .fingerStep, .jobAsks]
    private static let results: Set<MessageKind> = [.approvalResult, .askEnded, .jobEnded]
    private static let alwaysInReach: Set<MessageKind> = [.unlock, .unlockNotice, .askRuns, .askEnded]

    @Test("Each pair of messages has one order, and Unlock and Stop stay in reach [control:message-pairs]")
    func eachPairHasOneOrder() {
        #expect(Set(Self.order) == Set(MessageKind.allCases))
        for (place, first) in Self.order.enumerated() {
            for second in Self.order[(place + 1)...] {
                let plan = MessagePlan([first, second])
                let isBelow = Self.alwaysInReach.contains(second)
                    || Self.results.contains(second) && !Self.questions.contains(first)
                #expect(plan.shown == first, "\(first) \(second)")
                #expect(plan.below == (isBelow ? [second] : []), "\(first) \(second)")
                #expect(plan.waiting == (isBelow ? [] : [second]), "\(first) \(second)")
            }
        }
    }

    @Test("Only a question holds back a result, and no message gets lost, for each three [control:message-rules]")
    func noResultCoversAQuestion() {
        #expect(MessagePlan([]).visible.isEmpty)
        for first in Self.order {
            for second in Self.order {
                for third in Self.order {
                    let open: Set = [first, second, third]
                    let plan = MessagePlan(open)
                    #expect(Set(plan.visible + plan.waiting) == open)
                    #expect(plan.visible.count + plan.waiting.count == open.count)
                    #expect(open.isDisjoint(with: Self.questions) || plan.shown.map(Self.questions.contains) == true)
                    #expect(open.intersection(Self.alwaysInReach).isSubset(of: plan.visible))
                    #expect(!Self.results.contains(plan.shown ?? first) || open.isDisjoint(with: Self.questions))
                    #expect(!open.isDisjoint(with: Self.questions)
                        || open.intersection(Self.results).isSubset(of: plan.visible))
                }
            }
        }
    }

    @Test("VoiceOver speaks each new message one time, when it shows [control:message-voice]")
    func eachMessageIsSpokenOneTime() {
        var voice = MessageVoice()
        let question = OpenMessage(.jobAsks, key: "1", words: "Film asks.")
        let result = OpenMessage(.approvalResult, key: "2", words: "Time Ran Out.")
        let next = OpenMessage(.approvalResult, key: "3", words: "Denied.")

        #expect(voice.take([question], of: [question, result]) == ["Film asks."])
        #expect(voice.take([question], of: [question, result]).isEmpty)
        #expect(voice.take([result], of: [result]) == ["Time Ran Out."])
        #expect(voice.take([next], of: [next]) == ["Denied."])
        #expect(voice.take([], of: []).isEmpty)
        #expect(voice.take([next], of: [next]) == ["Denied."])
        #expect(voice.take([OpenMessage(.guide, words: nil)], of: [OpenMessage(.guide, words: nil)]).isEmpty)
    }

    @Test("A page and a panel show only the messages that need them [control:message-places]")
    func placesTakeTheirMessages() {
        func taken(_ place: MessagePlace) -> Set<MessageKind> {
            Set(MessageKind.allCases.filter(place.takes))
        }
        let approvals: Set<MessageKind> = [.approvalAsks, .approvalWaits, .approvalResult]
        let page = approvals.union([.jobAsks, .jobEnded])
        #expect(taken(.panel) == approvals)
        #expect(taken(.page) == page)
        #expect(taken(.workspace(isCovered: false, showsGuide: true)) == Set(MessageKind.allCases))
        #expect(taken(.workspace(isCovered: false, showsGuide: false)) == Set(MessageKind.allCases)
            .subtracting([.guide]))
        #expect(taken(.workspace(isCovered: true, showsGuide: true)).isDisjoint(with: page.union([
            .guide,
            .fingerStep
        ])))
    }
}

extension WorkspaceStore {
    var shownKinds: [MessageKind] {
        messages(in: .workspace(isCovered: false, showsGuide: false)).map(\.id.kind)
    }

    var hasJobNews: Bool {
        openMessages.contains { $0.id.kind == .jobAsks || $0.id.kind == .jobEnded }
    }
}

extension ClientBiometricUnlockTests {
    @Test("An old result hides no question and no step for the finger [control:client-message-old-result]")
    func oldResultHidesNoQuestion() async throws {
        let phone = try await askPhone()
        let request = try ApprovalRequest.sample()
        phone.store.applyApprovalControl(.approvalRequest(request))
        phone.store.applyApprovalControl(.approvalEnded(id: request.id, .expired))
        #expect(phone.store.shownKinds == [.approvalResult])

        let job = UUID()
        phone.store.jobs.board.follow(job)
        let dialog = try JobDialog(id: UUID(), title: "Replace?", message: "", choices: .openOnly(.needsMore))
        try phone.store.applyJobControl(.jobState(JobState(id: job, app: "Film", title: "", phase: .asks(dialog))))
        #expect(phone.store.shownKinds == [.jobAsks])
        #expect(phone.store.messages(in: .page).map(\.id.kind) == [.jobAsks])

        let target = try AskTarget.sample("Delete")
        phone.store.ask.id = UUID()
        phone.store.ask.state = .ended(.forYourFinger(target, isFoundByAI: false))
        phone.store.ask.pictureRevision = phone.store.displayFocusState.activeOutcome?.surfaceRevision
        #expect(phone.store.shownKinds == [.fingerStep])
        #expect(phone.store.askTargets == [target])
        try phone.store.applyApprovalControl(.approvalRequest(.sample()))
        #expect(phone.store.shownKinds == [.approvalAsks])
        #expect(phone.store.askTargets.isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("After a failed unlock, a strip hides neither the reason nor Unlock [control:client-message-unlock]")
    func stripHidesNoUnlock() async throws {
        let phone = try await approvalPhone()
        try await phone.transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { phone.store.canOfferBiometricMacUnlock }
        try phone.store.applyApprovalControl(.approvalRequest(.sample()))
        #expect(phone.store.shownKinds == [.approvalAsks, .unlock])

        let unlock = try #require(await phone.store.requestBiometricMacUnlock())
        let refusal = UnlockResultPayload(requestID: unlock, status: .refusedBiometryFailed)
        try await phone.transport.enqueueControl(.unlockResult(refusal))
        try await waitForCondition { phone.store.macUnlockState.noticeMessage != nil }
        #expect(phone.store.shownKinds == [.approvalAsks, .unlockNotice, .unlock])

        let text = try await recognizeRenderedLines(
            in: WorkspaceStatusBannersOverlay(store: phone.store),
            size: CGSize(width: 402, height: 400),
            style: .light
        ).map(\.text).joined(separator: "\n")
        for part in ["Review", "Dismiss", "Unlock"] {
            #expect(text.contains(part), "\(text)")
        }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("On a locked Mac and after an unlock, each result shows [control:client-message-unlock-result]")
    func unlockHidesNoResult() async throws {
        let phone = try await approvalPhone()
        try await phone.transport.enqueueControl(.hostLockState(Self.lockedHostState))
        try await waitForCondition { phone.store.canOfferBiometricMacUnlock }
        let job = UUID()
        phone.store.jobs.board.follow(job)
        try phone.store.applyJobControl(.jobState(JobState(id: job, app: "Film", title: "", phase: .ended(.finished))))
        #expect(phone.store.shownKinds == [.unlock, .jobEnded])
        let request = try ApprovalRequest.sample()
        phone.store.applyApprovalControl(.approvalRequest(request))
        phone.store.applyApprovalControl(.approvalEnded(id: request.id, .expired))
        #expect(phone.store.shownKinds == [.unlock, .approvalResult, .jobEnded])

        let result = UnlockResultPayload(requestID: UUID(), status: .unlocked)
        let token = phone.store.activeSessionToken
        await phone.store.handleIncomingUnlockResult(result, token: token)
        phone.store.ask.id = UUID()
        phone.store.ask.state = .ended(.nothingFound)
        #expect(phone.store.shownKinds == [.unlockNotice, .approvalResult, .askEnded, .jobEnded])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("News ends by itself in 6 seconds, but not behind a page or a failure [control:client-message-life]")
    func newsEndsByItself() async throws {
        let phone = try await approvalPhone()
        let store = phone.store
        let place = MessagePlace.workspace(isCovered: false, showsGuide: false)
        store.macUnlockState.noticeMessage = "Mac unlocked."
        #expect(store.messagesThatEnd(in: place).map(\.kind) == [.unlockNotice])
        store.handleIncomingInputBlock(.sharingStopped)
        store.showInputBlockNotice()
        #expect(store.messagesThatEnd(in: .page).isEmpty)
        store.isSceneActive = false
        #expect(store.messagesThatEnd(in: place).isEmpty)
        store.isSceneActive = true

        store.endMessages(store.messagesThatEnd(in: place))
        #expect(store.shownKinds == [.inputBlock])
        store.endMessages(store.messagesThatEnd(in: place))
        #expect(store.shownKinds.isEmpty)

        let token = store.activeSessionToken
        for (status, ends) in [(PowerActionStatus.done, true), (.failed, false)] {
            let result = PowerActionResult(requestID: UUID(), action: .lock, status: status)
            store.handleIncomingPowerActionResult(result, token: token)
            #expect(store.messagesThatEnd(in: place).map(\.kind) == (ends ? [.power] : []))
            store.endMessages(store.messagesThatEnd(in: place))
            #expect(store.shownKinds == (ends ? [] : [.power]))
        }
        store.clearPowerActionNotice()
        for (status, ends) in [(ClientClipboardPushStatus.applied, true), (.tooLarge, false)] {
            store.productivity.clipboardPushStatus = status
            #expect(store.messagesThatEnd(in: place).map(\.kind) == (ends ? [.clipboard] : []))
            store.endMessages(store.messagesThatEnd(in: place))
            #expect(store.shownKinds == (ends ? [] : [.clipboard]))
        }
        store.dismissClipboardPushStatus()

        store.macUnlockState.noticeMessage = WorkspaceStore.macUnlockNotice(for: .refusedBiometryFailed)
        store.macUnlockState.isFailureNotice = true
        store.displayFocusState.surfaceNoticeBanner = "Display state sync timed out."
        #expect(store.shownKinds == [.unlockNotice])
        #expect(store.messagesThatEnd(in: place).isEmpty)
        await store.disconnect(reason: "test complete")
    }

    @Test("The phone closes news that nobody closes [control:client-message-timer]", .timeLimit(.minutes(1)))
    func timerClosesNews() async throws {
        let store = ApprovalFixture.makeConnectedStore()
        store.macUnlockState.noticeMessage = "Mac unlocked."
        let times = NoticeTimes(short: .milliseconds(50), long: .milliseconds(50))
        func view(isCovered: Bool) -> some View {
            WorkspaceStatusBannersOverlay(store: store, isCovered: isCovered).environment(\.noticeTimes, times)
        }
        try await TestWindowLease.withWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100)) { window in
            let host = UIHostingController(rootView: view(isCovered: true))
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(200))
            #expect(store.macUnlockState.noticeMessage != nil)
            host.rootView = view(isCovered: false)
            try await waitForCondition { store.macUnlockState.noticeMessage == nil }
        }
    }

    @Test("After an unlock, the phone does not say that the Mac is locked [control:client-message-old-lock]")
    func unlockEndsTheNewsOfTheLock() async throws {
        let phone = try await approvalPhone()
        let token = phone.store.activeSessionToken
        let unlocked = HostLockStatePayload(
            isScreenLocked: false, isRemoteUnlockEnabled: true, isRemoteUnlockConfigured: true
        )
        for usesThePhone in [true, false] {
            let lock = try #require(await phone.store.requestLockMac())
            let done = PowerActionResult(requestID: lock, action: .lock, status: .done)
            phone.store.handleIncomingPowerActionResult(done, token: token)
            phone.store.handleIncomingHostLockState(Self.lockedHostState, token: token)
            #expect(phone.store.lastPowerActionNotice != nil)
            if usesThePhone {
                let result = UnlockResultPayload(requestID: UUID(), status: .unlocked)
                await phone.store.handleIncomingUnlockResult(result, token: token)
                phone.store.dismissMacUnlockNotice()
            } else {
                phone.store.handleIncomingHostLockState(unlocked, token: token)
            }
            #expect(phone.store.lastPowerActionNotice == nil)
            #expect(phone.store.shownKinds.isEmpty)
        }
        phone.store.handleIncomingHostLockState(Self.lockedHostState, token: token)
        let failed = PowerActionResult(requestID: UUID(), action: .sleep, status: .failed)
        phone.store.handleIncomingPowerActionResult(failed, token: token)
        phone.store.handleIncomingHostLockState(unlocked, token: token)
        #expect(phone.store.shownKinds == [.power])
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A click does not close a step for the finger that never showed [control:client-message-waiting-step]")
    func clickKeepsAStepThatWaits() async throws {
        let phone = try await askPhone()
        let request = try ApprovalRequest.sample()
        phone.store.applyApprovalControl(.approvalRequest(request))
        phone.store.ask.id = UUID()
        phone.store.ask.state = try .ended(.forYourFinger(.sample("Archive"), isFoundByAI: false))
        phone.store.ask.pictureRevision = phone.store.displayFocusState.activeOutcome?.surfaceRevision
        let click = InputEvent.pointerButton(button: .left, isDown: false, normalizedX: 0.5, normalizedY: 0.5)

        phone.store.closeFingerStep(after: [click])
        phone.store.applyApprovalControl(.approvalEnded(id: request.id, .withdrawn))
        phone.store.closeApproval(request.id)
        #expect(phone.store.shownKinds == [.fingerStep])
        phone.store.closeFingerStep(after: [click])
        #expect(phone.store.shownKinds.isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("A request that arrives over an open question starts its rest again [control:client-message-panel-rest]")
    func arrivalRestsTheOpenQuestion() async throws {
        let phone = try await approvalPhone()
        let job = UUID()
        phone.store.jobs.board.follow(job)
        let buttons = try DialogChoices.buttons([DialogButton(title: "Delete", isEnabled: true)])
        let dialog = try JobDialog(id: UUID(), title: "Delete?", message: "", choices: buttons)
        try phone.store.applyJobControl(.jobState(JobState(id: job, app: "Film", title: "", phase: .asks(dialog))))
        phone.store.applyJobControl(.jobSign(dialogID: dialog.id, number: 1))
        phone.store.openJobQuestion()
        let request = try ApprovalRequest.sample()

        for change in [ControlMessage.approvalRequest(request), .approvalEnded(id: request.id, .withdrawn)] {
            phone.store.jobPanelAppeared(at: .now - .seconds(1))
            let content = phone.store.panelContent
            phone.store.applyApprovalControl(change)
            await phone.store.answerJob(.press(button: 0), to: dialog.id)
            #expect(phone.store.jobs.board.waitingFor == nil)
            #expect(phone.store.panelContent != content)
        }
        await phone.store.disconnect(reason: "test complete")
    }

    @Test(
        "A new line above the answers starts their rest again and says the reason [control:client-message-panel-line]"
    )
    func newLineRestsTheAnswers() async throws {
        let phone = try await approvalPhone()
        let store = phone.store
        let job = UUID()
        store.jobs.board.follow(job)
        let buttons = try DialogChoices.buttons([DialogButton(title: "Delete", isEnabled: true)])
        let dialog = try JobDialog(id: UUID(), title: "Delete?", message: "", choices: buttons)
        try store.applyJobControl(.jobState(JobState(id: job, app: "Film", title: "", phase: .asks(dialog))))
        store.applyJobControl(.jobSign(dialogID: dialog.id, number: 1))
        store.openJobQuestion()
        store.jobs.hasChanged = true
        let sent = await phone.transport.sentControlMessages.count

        store.displayFocusState.pendingRequestID = UUID()
        store.jobPanelAppeared(at: .now - .seconds(1))
        let content = store.panelContent
        await store.answerJob(.press(button: 0), to: dialog.id)
        #expect(store.jobs.board.result == .notReady && !store.jobs.hasChanged)
        #expect(store.panelContent != content)
        store.displayFocusState.pendingRequestID = nil
        await store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.transport.sentControlMessages.count == sent)

        store.jobPanelAppeared(at: .now - .seconds(1))
        await store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.transport.sentControlMessages.count == sent + 1)
        store.applyJobControl(.jobAnswerResult(dialogID: dialog.id, .notReady))
        await store.answerJob(.press(button: 0), to: dialog.id)
        #expect(await phone.transport.sentControlMessages.count == sent + 1)
        await store.disconnect(reason: "test complete")
    }

    @Test("VoiceOver says why Ask did not start and how it ended behind its panel [control:client-message-ask-voice]")
    func askSpeaksItsEnd() async throws {
        let phone = try await askPhone()
        let place = MessagePlace.workspace(isCovered: false, showsGuide: false)
        _ = phone.store.takeWords(in: place)
        phone.store.startAsk("press Save")
        try await phone.finishCheck(.failed)
        #expect(phone.store.takeWords(in: place)?.contains("the check did not finish") == true)

        let id = try await phone.start("Next")
        #expect(phone.store.takeWords(in: place)?.contains("Looking at the Screen") == true)
        try await phone.receive(id, .choose([.sample("Next"), .sample("Next", x: 9000)]))
        #expect(phone.store.takeWords(in: .panel) == nil)
        try await phone.receive(id, .ended(.blocked(.passwordField)))
        let words = try #require(phone.store.takeWords(in: place))
        #expect(words.contains(String(localized: InputBlockReason.passwordField.nextStep(lockedMac: .unlockHere))))
        #expect(phone.store.takeWords(in: place) == nil)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("An answered question is over for the eye and for VoiceOver [control:client-message-answered]")
    func answeredQuestionIsNotSpokenAgain() async throws {
        let phone = try await approvalPhone()
        let place = MessagePlace.workspace(isCovered: false, showsGuide: false)
        let job = UUID()
        phone.store.jobs.board.follow(job)
        let buttons = try DialogChoices.buttons([DialogButton(title: "Keep Both", isEnabled: true)])
        let dialog = try JobDialog(id: UUID(), title: "Replace?", message: "", choices: buttons)
        try phone.store.applyJobControl(.jobState(JobState(id: job, app: "Film", title: "", phase: .asks(dialog))))
        phone.store.applyJobControl(.jobSign(dialogID: dialog.id, number: 1))
        #expect(phone.store.takeWords(in: place)?.contains("Film asks") == true)
        phone.store.openJobQuestion()
        phone.store.jobPanelAppeared(at: .now - .seconds(1))
        await phone.store.answerJob(.press(button: 0), to: dialog.id)
        phone.store.applyJobControl(.jobAnswerResult(dialogID: dialog.id, .done))

        #expect(phone.store.shownKinds == [.jobRuns])
        #expect(phone.store.takeWords(in: place) == nil)
        #expect(String(localized: phone.store.jobs.board.headline) == "Following Film")
        #expect(phone.store.jobs.board.detail(on: "Mac").isEmpty)
        await phone.store.disconnect(reason: "test complete")
    }

    @Test("VoiceOver speaks each refusal one time, also the same one again [control:client-message-events]")
    func eachEventIsSpokenOneTime() async throws {
        let phone = try await askPhone()
        let place = MessagePlace.workspace(isCovered: false, showsGuide: false)
        let store = phone.store
        let refusals: [(String, @MainActor () async -> Void)] = [
            ("Ask", { store.startAsk("press Next Page") }),
            ("menu", { store.productivity.menus.notice = "Letter did not run the command." }),
            ("display", { store.displayFocusState.surfaceNoticeBanner = "Display state sync timed out." }),
            ("unlock", { store.macUnlockState.noticeMessage = "Mac unlocked." }),
            ("clipboard", { store.productivity.clipboardPushStatus = .empty }),
            ("power", { store.productivity.lastPowerActionNotice = "Could not lock this Mac." })
        ]
        store.handleIncomingInputBlock(.viewOnly)
        for (name, refuse) in refusals {
            for _ in 0 ..< 2 {
                await refuse()
                #expect(store.takeWords(in: place) != nil, "\(name)")
                #expect(store.takeWords(in: place) == nil, "\(name)")
            }
            store.closeAsk()
            store.dismissMenuNotice()
            store.dismissSurfaceNotice()
            store.dismissMacUnlockNotice()
            store.dismissClipboardPushStatus()
            store.clearPowerActionNotice()
        }
        await store.disconnect(reason: "test complete")
    }

    @Test("After Do It and a lost connection, the phone does not say that no step happened [control:client-ask-lost]")
    func lostStepIsUnknown() async throws {
        let phone = try await askPhone()
        let early = try await phone.start("press Save")
        phone.store.applyAskControl(.askState(id: early, .ended(.lost)))
        #expect(phone.store.ask.title.key == "Ask Stopped")
        #expect(phone.store.sentence(of: phone.store.ask).contains("before a step"))

        phone.store.ask.rest = TapRest()
        await phone.store.stopAsk()
        let id = try await phone.start("press Save")
        let request = try await phone.receiveStep(id)
        try await waitForCondition { phone.store.isApprovalPanelOpen }
        phone.store.approvalPanelAppeared(at: .now - .seconds(1))
        phone.store.approve(request.id)
        try await waitForCondition { await phone.answers().count == 1 }
        phone.store.applyAskControl(.askState(id: id, .ended(.lost)))
        #expect(phone.store.sentence(of: phone.store.ask).contains("does not know if the step happened"))

        await phone.store.disconnect(reason: "test complete")
        #expect(phone.store.approvalCard?.phase == .unknownResult)
        phone.store.closeApproval(request.id)
        #expect(phone.store.shownKinds.isEmpty)
    }
}
