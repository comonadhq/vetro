import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

extension DictationSwitchTests {
    @Test("Words before a change of language count at Stop [control:voice-switch-words]")
    func wordsBeforeASwitchCount() async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            try #require(phone.backend.latestSession).emit(.finalized("hello"))
            #expect(await phone.dictated(1) == ["hello"])
            phone.store.switchDictationLanguage()
            try await waitForClientCondition(label: "the other language") {
                phone.backend.totalStarts == 2 && phone.store.dictationState.isMicrophoneOpen
            }
            await phone.store.stopDictation()
            #expect(phone.sentence == nil)
            await phone.store.toggleDictation()
            await phone.store.stopDictation()
            #expect(phone.sentence == "Vetro heard nothing. Tap to try again.")
        }
    }

    @Test("A later password field with no microphone shows no message about it [control:voice-password-once]")
    func laterPasswordFieldIsQuiet() async throws {
        try await withDictation { phone in
            await phone.store.startDictation()
            @MainActor func focus(_ field: UInt32, isPassword: Bool) {
                phone.store.handleIncomingTextFocus(
                    TextFocus(field: field, isOneLine: true, isPassword: isPassword, cursor: nil)
                )
            }
            focus(4, isPassword: true)
            #expect(phone.sentence == "Vetro does not listen in a password field. Type it instead.")
            focus(5, isPassword: false)
            focus(6, isPassword: true)
            #expect(phone.sentence == nil)
        }
    }

    @Test("An answer to iOS ends the question at once, and Vetro still waits to listen [control:voice-question-ends]")
    func answerEndsTheQuestionAtOnce() async throws {
        try await withDictation { phone in
            phone.backend.holdMicrophoneQuestion()
            let start = Task { await phone.store.startDictation() }
            try await waitForClientCondition(label: "the question") { phone.backend.isMicrophoneQuestionShown }
            await phone.store.handleScenePhaseChange(.inactive)
            #expect(phone.store.isMicrophoneQuestionOpen)
            phone.backend.answerMicrophoneQuestion(.granted)
            try await waitForClientCondition(label: "the answer") { !phone.store.isMicrophoneQuestionOpen }
            #expect(phone.store.isAskingForMicrophone)
            await phone.store.handleScenePhaseChange(.active)
            await start.value
            #expect(!phone.store.isAskingForMicrophone)
            #expect(phone.backend.openedMicrophoneCount == 1)
        }
    }

    @Test("A sentence that asks for a tap has its button [control:voice-message-buttons]")
    func sentencesHaveTheirButton() async throws {
        try await withDictation { phone in
            func banner() async throws -> String {
                try await recognizeRenderedLines(in: WorkspaceStatusBannersOverlay(store: phone.store), style: .light)
                    .map(\.text).joined(separator: " ")
            }
            phone.store.productivity.dictationDownload = .ready("en-GB")
            #expect(phone.store.canGoOnDictating)
            let ready = try await banner()
            #expect(ready.contains("is ready. Tap to speak.") && ready.contains("Speak"), "\(ready)")
            phone.store.productivity.dictationDownload = nil

            phone.store.productivity.dictationState = .failed(.ended(.microphoneChanged))
            let changed = try await banner()
            #expect(changed.contains("Tap to go on.") && changed.contains("Speak"), "\(changed)")
            phone.store.productivity.dictationState = .failed(.permissionDenied)
            let refused = try await banner()
            #expect(refused.contains("Open Settings") && !refused.contains("Speak"), "\(refused)")
        }
    }

    @Test("In the list of languages, a finished download asks for no tap [control:voice-ready-in-the-list]")
    func listAsksForNoTap() async throws {
        try await withDictation { phone in
            phone.store.productivity.dictationDownload = .ready("de-DE")
            #expect(phone.store.spokenDownloadEnd?.key == "%@ is ready. Tap to speak.")
            phone.store.productivity.isDictationSheetOpen = true
            #expect(phone.store.spokenDownloadEnd?.key == "%@ is ready.")
            phone.store.productivity.dictationDownload = .failed("de-DE")
            #expect(phone.store.spokenDownloadEnd?.key.contains("did not download") == true)
        }
    }

    @Test("Only an open microphone is red [control:voice-red]")
    func onlyAnOpenMicrophoneIsRed() {
        let states: [ClientDictationState] = [
            .idle, .preparing, .listening(volatileText: ""), .finalizing, .failed(.permissionDenied)
        ]
        #expect(states.map(\.microphoneTint) == [.blue, .blue, .red, .blue, .blue])
    }
}
