import CoreProtocol
import Foundation
import SwiftUI
import Testing
@testable import VetroClient

extension ClientBiometricUnlockTests {
    @Test(
        "Allow starts the microphone of Ask with no second tap [control:voice-question-ask]",
        arguments: [false, true]
    )
    func allowStartsAsk(isActiveBeforeTheAnswer: Bool) async throws {
        let phone = try await askPhone()
        let backend = FakeDictationBackend()
        backend.holdMicrophoneQuestion()
        phone.store.voiceRemote.startListening(on: phone.store, backend: backend)
        try await waitForClientCondition(label: "the question") { backend.isMicrophoneQuestionShown }
        await phone.store.handleScenePhaseChange(.inactive)
        if isActiveBeforeTheAnswer {
            await phone.store.handleScenePhaseChange(.active)
            backend.answerMicrophoneQuestion(.granted)
        } else {
            backend.answerMicrophoneQuestion(.granted)
            try await Task.sleep(for: .milliseconds(60))
            #expect(backend.openedMicrophoneCount == 0)
            await phone.store.handleScenePhaseChange(.active)
        }
        try await waitForClientCondition(timeout: .seconds(3), label: "the microphone") {
            phone.store.voiceRemote.draft.phase == .listening
        }
        #expect(backend.openedMicrophoneCount == 1)
        await phone.store.disconnect(reason: "test complete")
    }
}

private extension AskRequest {
    var isStart: Bool {
        if case .start = self { true } else { false }
    }
}
