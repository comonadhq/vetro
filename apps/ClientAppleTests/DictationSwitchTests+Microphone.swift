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
                try await Task.sleep(for: .milliseconds(60))
                #expect(phone.backend.openedMicrophoneCount == 0)
                await phone.store.handleScenePhaseChange(.active)
            }
            try await Task.sleep(for: .milliseconds(60))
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
            try await Task.sleep(for: .milliseconds(60))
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
