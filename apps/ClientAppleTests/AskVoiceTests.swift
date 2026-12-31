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

    @Test("The notice about a card goes away with the card, and typing shows none [control:voice-card-notice]")
    func cardNoticeGoesWithTheCard() async throws {
        let phone = try await askPhone()
        let store = phone.store
        let id = try await phone.start("press Save")
        let typed = try await phone.receiveStep(id)
        try await waitForClientCondition { store.isApprovalPanelOpen }
        #expect(store.voiceRemote.notice == nil)
        store.applyApprovalControl(.approvalEnded(id: typed.id, .done))
        store.closeApproval(typed.id)
        store.closeAsk()

        let backend = FakeDictationBackend()
        store.voiceRemote.startListening(on: store, backend: backend)
        try await waitForClientCondition { store.voiceRemote.draft.phase == .listening }
        let request = try ApprovalRequest.sample()
        store.applyApprovalControl(.approvalRequest(request))
        #expect(store.voiceRemote.phase == .pausedForApproval)
        #expect(store.voiceRemote.notice?.key == "Answer the card by hand first. Your voice can’t approve.")
        store.applyApprovalControl(.approvalEnded(id: request.id, .done))
        #expect(store.voiceRemote.notice == nil)
        #expect(store.voiceRemote.phase == .idle)
        await store.disconnect(reason: "test complete")
    }
}

private extension AskRequest {
    var isStart: Bool {
        if case .start = self { true } else { false }
    }
}
