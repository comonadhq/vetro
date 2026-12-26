import AgentHook
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

@Suite("A coding agent asks for one command, and the phone answers", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct HostAgentHookTests {
    private let made = MadeFolders()
    private let request = AgentHookRequest(
        folder: "/Users/sam/garden",
        command: "rm -rf build\n./deploy --token s3cret"
    )

    @Test("An approval on the phone gives the agent one allow for the exact command [control:host-agent-allow]")
    func approvalAllowsTheExactCommand() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }

        let answer = ask(request, harness.controller)
        let shown = try await harness.nextApprovalRequest()
        let expected = try AgentCommand(folder: request.folder, command: request.command)
        #expect(shown.subject == .agentCommand(expected))
        try await harness.answer(shown, .approved)

        #expect(await answer.value == .allow)
        #expect(try await harness.nextApprovalEnd() == .init(id: shown.id, end: .done))
        let entries = harness.auditLog.readEntries()
        #expect(entries.map(\.result) == ["started", "done"])
        let text = String(describing: entries)
        #expect(text.contains("agent_command"))
        #expect(!text.contains("s3cret") && !text.contains("garden"))
    }

    @Test("A denial and a lost phone refuse the command [control:host-agent-deny]")
    func denialAndLostPhoneRefuse() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }

        let denied = ask(request, harness.controller)
        try await harness.answer(harness.nextApprovalRequest(), .denied)
        #expect(await denied.value == .denied)

        let lost = ask(request, harness.controller)
        _ = try await harness.nextApprovalRequest()
        await harness.client.close()
        #expect(await lost.value == .notApproved)
    }

    @Test("When the phone cannot get the question, the agent asks on the Mac [control:host-agent-no-decision]")
    func agentAsksOnTheMac() async throws {
        let alone = makeRemoteSetupHost(hostTailnet: nil)
        try turnOn(alone)
        defer { alone.turnOffAgentHook() }
        #expect(await ask(request, alone).value == .noDecision)

        let harness = try await startMac(features: .v1Baseline.subtracting(.agentCommands))
        defer { Task { await harness.stop() } }
        #expect(await ask(request, harness.controller).value == .noDecision)

        let current = try await startMac()
        defer { Task { await current.stop() } }
        let long = AgentHookRequest(
            folder: "/",
            command: String(repeating: "x", count: AgentCommand.maxCommandBytes + 1)
        )
        #expect(await ask(long, current.controller).value == .noDecision)
        #expect(current.auditLog.readEntries().isEmpty)
    }

    @Test(
        "After 3 refusals the phone gets no question until the owner ends the pause [control:host-agent-pause]"
    )
    func threeRefusalsPause() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        for _ in 1 ... 3 {
            #expect(!harness.controller.isAgentPaused)
            let answer = ask(request, harness.controller)
            try await harness.answer(harness.nextApprovalRequest(), .denied)
            #expect(await answer.value == .denied)
        }

        #expect(harness.controller.isAgentPaused)
        #expect(await ask(request, harness.controller).value == .noDecision)
        #expect(harness.auditLog.readEntries().count == 3)

        harness.controller.endAgentPause()
        let answer = ask(request, harness.controller)
        try await harness.answer(harness.nextApprovalRequest(), .approved)
        #expect(await answer.value == .allow)
    }

    @Test("An agent that stops takes its question from the phone [control:host-agent-gone]")
    func agentThatStopsEndsItsQuestion() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        let answers = AgentAnswers()

        let question = Task { await harness.controller.answerAgent(request, reply: answers.take) }
        let shown = try await harness.nextApprovalRequest()
        question.cancel()

        #expect(try await harness.nextApprovalEnd() == .init(id: shown.id, end: .withdrawn))
        await question.value
        #expect(answers.all == [.notApproved])
        #expect(!harness.controller.isAgentPaused)
    }

    @Test("Turning off ends an open question and gives the settings file back [control:host-agent-off]")
    func turningOffEndsTheQuestion() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }
        let file = harness.controller.agentHook.services.usualFile
        #expect(try String(contentsOf: file, encoding: .utf8).contains("VetroAsk"))

        let answer = ask(request, harness.controller)
        let shown = try await harness.nextApprovalRequest()
        harness.controller.turnOffAgentHook()

        #expect(await answer.value == .noDecision)
        #expect(try await harness.nextApprovalEnd() == .init(id: shown.id, end: .withdrawn))
        #expect(try String(contentsOf: file, encoding: .utf8) == Self.oldSettings)
        #expect(harness.controller.agentHook.status == .off)
        #expect(await ask(request, harness.controller).value == .noDecision)
    }

    @Test("When Vetro for Mac quits, the agent asks on the Mac [control:host-agent-quit]")
    func quitGivesNoDecision() async throws {
        let harness = try await startMac()
        defer { Task { await harness.stop() } }

        let answer = ask(request, harness.controller)
        _ = try await harness.nextApprovalRequest()
        await harness.controller.shutdownForTermination()

        #expect(await answer.value == .noDecision)
        #expect(!harness.controller.isAgentPaused)
    }

    private func startMac(features: ProtocolFeatureSet = .v1Baseline) async throws -> BiometricUnlockTestHarness {
        let harness = try await BiometricUnlockTestHarness.start(
            initialScreenLocked: false,
            expectedPasswordToUnlock: nil,
            sendHello: false
        )
        try turnOn(harness.controller)
        try await harness.send(.hello(
            HelloPayload(deviceName: "Owner iPhone", supportsHEVC: true, features: features)
        ))
        try await waitUntilMain { harness.controller.activeSessionWelcomeSent }
        return harness
    }

    private static let oldSettings = "{ \"model\": \"opus\" }\n"

    private func turnOn(_ controller: HostSessionController) throws {
        made.add(controller.agentHook.services.folder)
        let file = controller.agentHook.services.usualFile
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(Self.oldSettings.utf8).write(to: file)
        controller.previewAgentHook()
        try controller.turnOnAgentHook(#require(controller.agentHook.change))
        try #require(controller.agentHook.server != nil)
    }

    private func ask(_ request: AgentHookRequest, _ controller: HostSessionController) -> Task<AgentHookAnswer, Never> {
        let path = controller.agentHook.services.socketPath
        return Task {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    continuation.resume(returning: AgentHookClient.ask(request, at: path))
                }
            }
        }
    }
}
