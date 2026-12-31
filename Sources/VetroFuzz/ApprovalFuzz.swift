import CoreProtocol
import Foundation

struct ApprovalFuzz {
    static let streamSalt: UInt64 = 0xA020_0246_2026_1224

    private let seeds: [[UInt8]]

    init() throws {
        let id = UUID(uuidString: "11111111-2222-4333-8444-555555555555") ?? UUID()
        let nonce = Data(repeating: 0x5A, count: ApprovalRequest.nonceByteCount)
        let command = try AgentCommand(folder: "/Users/a", command: "ls -l")
        let prompt = try MacPromptApproval(
            prompt: .permission,
            title: "“Terminal” would like to access files in your Desktop folder.",
            message: "Allow access to Desktop?",
            allowLabel: "Allow",
            denyLabel: "Don’t Allow"
        )
        let messages: [ControlMessage] = try [
            .approvalRequest(ApprovalRequest(id: id, nonce: nonce, secondsLeft: 120, subject: .test)),
            .approvalRequest(ApprovalRequest(id: id, nonce: nonce, secondsLeft: 120, subject: .agentCommand(command))),
            .approvalRequest(ApprovalRequest(id: id, nonce: nonce, secondsLeft: 120, subject: .macPrompt(prompt))),
            .approvalAnswer(ApprovalAnswer(id: id, nonce: nonce, decision: .approved)),
            .approvalEnded(id: id, .done),
            .macPrompt(.permission),
            .askReadiness(isOn: true)
        ]
        seeds = try messages.map { try Array($0.encode()) }
    }

    func decodeMutatedSeeds(rng: inout SplitMix64) -> Int {
        var bytes = seeds[rng.nextIndex(below: seeds.count)]
        for _ in 0 ... rng.nextIndex(below: 3) {
            bytes[rng.nextIndex(below: bytes.count)] = UInt8(truncatingIfNeeded: rng.next())
        }
        guard let message = try? ControlMessage.decode(Data(bytes)) else {
            return 0
        }
        guard (try? message.encode()) == Data(bytes) else {
            preconditionFailure("Decoded approval ControlMessage changed its bytes.")
        }
        return 1
    }
}
