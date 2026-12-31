import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("A question of macOS that comes back", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostMacPromptReturnTests {
    @Test("A question behind another window comes back to the phone after it [control:mac-prompt-behind]")
    func questionComesBackAfterAnotherWindow() async throws {
        let promptFinder = MutablePromptBox(nil)
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false, expectedPasswordToUnlock: nil, sendHello: false
        )
        defer { Task { await harness.stop() } }
        harness.controller.macPromptFinder = promptFinder
        harness.controller.macPromptInspector = FakePromptInspector { _ in .done }
        try await harness.sendHello()
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }
        let question = OpenMacPrompt(prompt: .permission, window: 501, ownerPID: 77)
        promptFinder.set(question)
        harness.controller.pollMacPromptForNotifications()
        let first = try await harness.nextApprovalRequest()

        promptFinder.set(OpenMacPrompt(prompt: .password, window: 502, ownerPID: 78))
        harness.controller.pollMacPromptForNotifications()
        #expect(try await harness.nextApprovalEnd() == ApprovalEnding(id: first.id, end: .withdrawn))
        try await waitUntilMain { !harness.controller.approvalDesk.isAsking }
        promptFinder.set(question)
        harness.controller.pollMacPromptForNotifications()

        #expect(try await harness.nextApprovalRequest().subject == first.subject)
    }
}
