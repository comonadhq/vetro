import Foundation

public struct MacPromptApproval: Equatable, Sendable {
    public static let maxTitleBytes = 240
    public static let maxMessageBytes = 1024
    public static let maxButtonLabelBytes = 80

    public let prompt: MacPrompt
    public let title: String
    public let message: String
    public let allowLabel: String
    public let denyLabel: String

    public init(
        prompt: MacPrompt,
        title: String,
        message: String,
        allowLabel: String,
        denyLabel: String
    ) throws(ProtocolError) {
        guard prompt.supportsRemoteDialogAction else {
            throw .valueOutOfRange("mac prompt approval does not support prompt \(prompt.rawValue)")
        }
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              title.utf8.count <= Self.maxTitleBytes
        else {
            throw .valueOutOfRange("mac prompt approval title is empty or too long")
        }
        guard message.utf8.count <= Self.maxMessageBytes else {
            throw .valueOutOfRange("mac prompt approval message too long")
        }
        guard !allowLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              allowLabel.utf8.count <= Self.maxButtonLabelBytes
        else {
            throw .valueOutOfRange("mac prompt approval allow label is empty or too long")
        }
        guard !denyLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              denyLabel.utf8.count <= Self.maxButtonLabelBytes
        else {
            throw .valueOutOfRange("mac prompt approval deny label is empty or too long")
        }
        self.prompt = prompt
        self.title = title
        self.message = message
        self.allowLabel = allowLabel
        self.denyLabel = denyLabel
    }
}

public enum ApprovalSubject: Equatable, Sendable {
    case test
    case agentCommand(AgentCommand)
    case askStep(AskStep)
    case macPrompt(MacPromptApproval)

    public var label: String {
        switch self {
        case .test: "test"
        case .agentCommand: "agent_command"
        case let .askStep(step): "ask_\(step.action.label)"
        case let .macPrompt(prompt):
            prompt.prompt == .permission ? "mac_permission_prompt" : "mac_system_prompt"
        }
    }

    public var place: String? {
        if case let .askStep(step) = self { step.app } else { nil }
    }

    public var features: ProtocolFeatureSet {
        switch self {
        case .test: .approvals
        case .agentCommand: [.approvals, .agentCommands]
        case .askStep: [.approvals, .ask]
        case .macPrompt: [.approvals, .macPrompts, .macPromptApprovals]
        }
    }

    var featureName: String {
        switch self {
        case .test: "approvals"
        case .agentCommand: "agentCommands"
        case .askStep: "ask"
        case .macPrompt: "macPromptApprovals"
        }
    }
}

public struct ApprovalRequest: Equatable, Identifiable, Sendable {
    public static let nonceByteCount = 32
    public static let secondsRange: ClosedRange<UInt8> = 1 ... 120

    public let id: UUID
    public let nonce: Data
    public let secondsLeft: UInt8
    public let subject: ApprovalSubject

    public init(id: UUID, nonce: Data, secondsLeft: UInt8, subject: ApprovalSubject) throws(ProtocolError) {
        guard nonce.count == Self.nonceByteCount else {
            throw .valueOutOfRange("approval nonce must be \(Self.nonceByteCount) bytes")
        }
        guard Self.secondsRange.contains(secondsLeft) else {
            throw .valueOutOfRange("approval time out of range")
        }
        self.id = id
        self.nonce = nonce
        self.secondsLeft = secondsLeft
        self.subject = subject
    }
}

public enum ApprovalDecision: UInt8, Equatable, Sendable {
    case approved = 1
    case denied = 2
}

public struct ApprovalAnswer: Equatable, Sendable {
    public let id: UUID
    public let nonce: Data
    public let decision: ApprovalDecision

    public init(id: UUID, nonce: Data, decision: ApprovalDecision) throws(ProtocolError) {
        guard nonce.count == ApprovalRequest.nonceByteCount else {
            throw .valueOutOfRange("approval nonce must be \(ApprovalRequest.nonceByteCount) bytes")
        }
        self.id = id
        self.nonce = nonce
        self.decision = decision
    }
}

public enum ApprovalEnd: UInt8, CaseIterable, Equatable, Sendable {
    case done = 1
    case denied = 2
    case expired = 3
    case withdrawn = 4
    case changed = 5
    case failed = 6
}

extension ControlMessage {
    var answerFeature: (feature: ProtocolFeatureSet, name: String)? {
        switch self {
        case let .approvalRequest(request):
            (request.subject.features, request.subject.featureName)
        case .approvalAnswer, .approvalEnded:
            (.approvals, "approvals")
        case .jobRequest, .jobState, .jobSign, .jobAnswerResult:
            (.jobs, "jobs")
        case .askRequest(_, .locate):
            ([.ask, .askGuidance], "askGuidance")
        case .askRequest, .askState:
            (.ask, "ask")
        case .askReadiness:
            ([.ask, .askReadiness], "askReadiness")
        case .macPrompt(.permission):
            ([.macPrompts, .permissionPrompts], "permissionPrompts")
        case .macPrompt:
            (.macPrompts, "macPrompts")
        case .leaveField:
            (.leaveField, "leaveField")
        case .passwordFill:
            (.passwordPromptFill, "passwordPromptFill")
        case .biometricReconfirm:
            (.biometricReconfirm, "biometricReconfirm")
        default:
            nil
        }
    }
}
