import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

extension DictationSwitchTests {
    @Test(
        "Allow starts dictation with no second tap, and never while Vetro is inactive [control:voice-question-key]",
        arguments: [false, true]
    )
    func allowStartsDictation(isActiveBeforeTheAnswer: Bool) async throws {
        try await withDictation { phone in
            phone.backend.holdMicrophoneQuestion()
            let start = Task { await phone.store.startDictation() }
            try await waitForClientCondition(label: "the question") { phone.backend.isMicrophoneQuestionShown }
            await phone.store.handleScenePhaseChange(.inactive)
            await phone.store.setWorkspaceFocused(false)
            if isActiveBeforeTheAnswer {
                await phone.store.handleScenePhaseChange(.active)
                phone.backend.answerMicrophoneQuestion(.granted)
            } else {
                phone.backend.answerMicrophoneQuestion(.granted)
                try await Task.sleep(for: .milliseconds(30))
                #expect(phone.backend.openedMicrophoneCount == 0)
                await phone.store.handleScenePhaseChange(.active)
            }
            try await Task.sleep(for: .milliseconds(30))
            #expect(phone.backend.openedMicrophoneCount == 0)
            await phone.store.setWorkspaceFocused(true)
            await start.value
            #expect(phone.backend.openedMicrophoneCount == 1)
            #expect(phone.store.dictationState == .listening(volatileText: ""))
        }
    }

    @Test("The background during the question of iOS opens no microphone [control:voice-question-background]")
    func backgroundDuringTheQuestionStartsNothing() async throws {
        try await withDictation { phone in
            phone.backend.holdMicrophoneQuestion()
            let start = Task { await phone.store.startDictation() }
            try await waitForClientCondition(label: "the question") { phone.backend.isMicrophoneQuestionShown }
            await phone.store.handleScenePhaseChange(.inactive)
            await phone.store.handleScenePhaseChange(.background)
            phone.backend.answerMicrophoneQuestion(.granted)
            await phone.store.handleScenePhaseChange(.active)
            await start.value
            try await Task.sleep(for: .milliseconds(30))
            #expect(phone.backend.openedMicrophoneCount == 0)
            #expect(!phone.store.dictationState.isActive)
        }
    }

    @Test("Don't Allow says where to allow the microphone [control:voice-question-refused]")
    func refusalNamesTheSettings() async throws {
        try await withDictation { phone in
            phone.backend.setPermission(.microphoneDenied)
            await phone.store.startDictation()
            #expect(phone.sentence == "Vetro can’t hear you. Allow Microphone in Settings.")
            #expect(phone.backend.openedMicrophoneCount == 0)
        }
    }

    @Test("Dictation starts with no keyboard, and none opens for it [control:voice-start-no-keyboard]")
    func dictationNeedsNoKeyboard() async throws {
        try await withDictation { phone in
            phone.store.applyScreenSetup(ScreenSetup(model: .touch, view: .full, isKeyboardShown: false))
            #expect(phone.store.shownKeyboard == nil)
            await phone.store.toggleDictation()
            #expect(phone.backend.openedMicrophoneCount == 1)
            #expect(phone.store.dictationState.isMicrophoneOpen)
            #expect(phone.store.shownKinds.contains(.openMicrophone))
            phone.store.settleWaitingKeyboard()
            #expect(phone.store.shownKeyboard == nil)
            await phone.store.toggleDictation()
            #expect(!phone.store.dictationState.isActive)
        }
    }

    enum Interruption: CaseIterable {
        case left, page, taken

        var sentence: String {
            switch self {
            case .left: "You left Vetro, so it stopped listening."
            case .page: "A page covered the Mac, so Vetro stopped listening."
            case .taken: "Dictation stopped. Tap the microphone to start again."
            }
        }
    }

    @Test(
        "Each block of the Mac closes the microphone, and no later word goes out [control:voice-block-closes]",
        arguments: InputBlockReason.allCases
    )
    func eachBlockClosesTheMicrophone(reason: InputBlockReason) async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            phone.store.handleIncomingInputBlock(reason)
            #expect(!phone.store.dictationState.isActive)
            #expect(phone.store.visibleInputBlock == reason)
            session.emit(.finalized("a secret"))
            await phone.store.startDictation()
            try await Task.sleep(for: .milliseconds(30))
            #expect(phone.backend.openedMicrophoneCount == 1)
            #expect(session.cancelledCount == 1)
            #expect(await phone.sentWords.isEmpty)
        }
    }

    @Test("Vetro does not listen in a password field [control:voice-block-password]")
    func passwordFieldClosesTheMicrophone() async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            session.emit(.volatile("hunter two"))
            try await waitForClientCondition { phone.store.dictationState == .listening(volatileText: "hunter two") }
            phone.store.handleIncomingTextFocus(TextFocus(field: 4, isOneLine: true, isPassword: true, cursor: nil))
            #expect(phone.sentence == "Vetro does not listen in a password field. Type it instead.")
            await phone.store.startDictation()
            #expect(phone.backend.openedMicrophoneCount == 1)
            phone.store.handleIncomingTextFocus(TextFocus(field: 5, isOneLine: true, cursor: nil))
            #expect(phone.sentence == nil)
        }
    }

    @Test("Secure Input with no password field in the picture closes the microphone [control:voice-block-secure]")
    func secureInputClosesTheMicrophone() async throws {
        try await withDictation { phone in
            @MainActor func report(isSecure: Bool) async {
                let state = PasswordFillStatePayload(
                    isEnabled: false, isConfigured: false, isSecureInputActive: isSecure
                )
                await phone.store.handleIncomingPasswordFill(.state(state), token: phone.store.activeSessionToken)
            }
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            await report(isSecure: true)
            phone.store.handleIncomingTextFocus(nil)
            #expect(phone.sentence == "Vetro does not listen in a password field. Type it instead.")
            session.emit(.finalized("a secret"))
            await phone.store.startDictation()
            await phone.store.dispatchDictatedInput(
                .dictatedText("a queued secret"), dictationEpoch: phone.store.productivity.dictationEpoch
            )
            try await Task.sleep(for: .milliseconds(30))
            #expect(phone.backend.openedMicrophoneCount == 1 && session.cancelledCount == 1)
            #expect(await phone.sentWords.isEmpty)
            await report(isSecure: false)
            #expect(phone.sentence == nil)
            await phone.store.startDictation()
            #expect(phone.backend.openedMicrophoneCount == 2)
        }
    }

    @Test("The lock of the Mac closes the microphone [control:voice-block-lock]")
    func lockedMacClosesTheMicrophone() async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            let locked = HostLockStatePayload(
                isScreenLocked: true, isRemoteUnlockEnabled: false, isRemoteUnlockConfigured: false
            )
            phone.store.handleIncomingHostLockState(locked, token: phone.store.activeSessionToken)
            #expect(!phone.store.dictationState.isActive)
            #expect(phone.store.visibleInputBlock == .screenLocked)
            try await waitForClientCondition(label: "the closed microphone") { session.cancelledCount == 1 }
        }
    }

    @Test("An open microphone stays in reach below each other message [control:voice-in-reach]")
    func openMicrophoneStaysInReach() async throws {
        try await withDictation { phone in
            phone.store.productivity.fileTransferProgress = .unconfirmed(fileName: "trip.pdf")
            await phone.store.startDictation()
            #expect(phone.store.shownKinds == [.fileTransfer, .openMicrophone])
            await phone.store.stopDictation()
            #expect(phone.store.shownKinds == [.fileTransfer])
        }
    }

    @Test(
        "A change of the microphone keeps the last words and ends [control:voice-microphone-changed]",
        arguments: [
            (DictationCancellationReason.microphoneChanged, "The microphone changed. Tap to go on."),
            (.microphoneTaken, "A call or another app took the microphone. Tap to go on.")
        ]
    )
    func changeOfTheMicrophoneEndsCleanly(reason: DictationCancellationReason, sentence: String) async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            session.holdFinish()
            session.emit(.finalized("see you"))
            session.emit(.interrupted(reason))
            session.emit(.interrupted(reason))
            try await phone.waitForTheLastWords()
            session.releaseFinish(lastWords: " at nine")
            #expect(await phone.dictated(2) == ["see you", " at nine"])
            try await waitForClientCondition(label: "the end") { !phone.store.dictationState.isActive }
            #expect(phone.sentence == sentence)
            #expect(session.finishedCount == 1 && phone.backend.totalStarts == 1)
            #expect(phone.store.canGoOnDictating)
            await phone.store.toggleDictation()
            #expect(phone.backend.totalStarts == 2 && phone.store.dictationState.isMicrophoneOpen)
        }
    }

    @Test("45 quiet seconds end the microphone, and a word starts the time again [control:voice-quiet-end]")
    func quietEndsTheMicrophone() async throws {
        let clock = ClientManualClock()
        try await withDictation(voiceClock: clock) { phone in
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            await clock.waitForSleeps(1)
            clock.advance(by: .seconds(44))
            session.emit(.finalized("hello"))
            await clock.waitForSleeps(2)
            clock.advance(by: .seconds(44))
            #expect(await phone.dictated(1) == ["hello"])
            #expect(phone.store.dictationState.isMicrophoneOpen)
            clock.advance(by: .seconds(1))
            try await waitForClientCondition(label: "the end") { !phone.store.dictationState.isActive }
            #expect(phone.sentence == "Stopped after 45 quiet seconds.")
            #expect(session.finishedCount == 1 && session.cancelledCount == 0)
        }
    }

    @Test("A finish that hangs ends after 3 seconds and says so [control:voice-finish-limit]")
    func hungFinishEnds() async throws {
        let clock = ClientManualClock()
        try await withDictation(voiceClock: clock) { phone in
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            await clock.waitForSleeps(1)
            session.holdFinish()
            session.emit(.finalized("see you"))
            #expect(await phone.dictated(1) == ["see you"])
            await clock.waitForSleeps(2)
            let stop = Task { await phone.store.stopDictation() }
            await clock.waitForSleeps(3)
            clock.advance(by: .milliseconds(2999))
            #expect(phone.store.dictationState == .finalizing)
            clock.advance(by: .milliseconds(1))
            try await waitForClientCondition(label: "the end") { !phone.store.dictationState.isActive }
            await stop.value
            #expect(phone.sentence == "Vetro missed the last words. Check your text.")
            #expect(session.cancelledCount == 1)
            #expect(await phone.sentWords == ["see you"])
        }
    }

    @Test(
        "Each end of dictation gives its reason in one line [control:voice-end-reason]",
        arguments: Interruption.allCases
    )
    func eachEndGivesItsReason(end: Interruption) async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            let session = try #require(phone.backend.latestSession)
            switch end {
            case .left:
                await phone.store.handleScenePhaseChange(.inactive)
                await phone.store.handleScenePhaseChange(.active)
            case .page:
                await phone.store.setModalPresented(true)
                await phone.store.setModalPresented(false)
            case .taken:
                session.emit(.interrupted(.audioUnavailable))
                try await waitForClientCondition(label: "the end") { !phone.store.dictationState.isActive }
            }
            #expect(phone.sentence == end.sentence)
            #expect(!phone.store.dictationState.isActive)
        }
    }

    @Test("A reason that needs no answer goes away by itself, and words end with none [control:voice-end-news]")
    func newsGoesAwayByItself() async throws {
        try await withDictation { phone in
            let place = MessagePlace.workspace(isCovered: false, showsGuide: false)
            await phone.store.startDictation()
            await phone.store.stopDictation()
            #expect(phone.sentence == "Vetro heard nothing. Tap to try again.")
            let news = phone.store.messagesThatEnd(in: place)
            #expect(news.map(\.kind) == [.dictation])
            phone.store.endMessages(news)
            #expect(phone.sentence == nil)

            await phone.store.startDictation()
            try #require(phone.backend.latestSession).emit(.finalized("hello"))
            #expect(await phone.dictated(1) == ["hello"])
            await phone.store.stopDictation()
            #expect(phone.sentence == nil)
        }
    }
}

extension DictationSwitchTests.Phone {
    var sentWords: [String] {
        get async {
            await transport.sentInputEvents.compactMap { if case let .dictatedText(text) = $0 { text } else { nil } }
        }
    }

    var sentence: String? {
        guard case let .localized(text) = store.dictationBanner else { return nil }
        return text.key
    }
}
