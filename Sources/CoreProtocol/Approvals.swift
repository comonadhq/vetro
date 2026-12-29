import Foundation

public enum ApprovalSubject: Equatable, Sendable {
    case test
    case agentCommand(AgentCommand)
    case askStep(AskStep)

    public var label: String {
        switch self {
        case .test: "test"
        case .agentCommand: "agent_command"
        case let .askStep(step): "ask_\(step.action.label)"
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
        }
    }

    var featureName: String {
        switch self {
        case .test: "approvals"
        case .agentCommand: "agentCommands"
        case .askStep: "ask"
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
        case .macPrompt(.permission):
            ([.macPrompts, .permissionPrompts], "permissionPrompts")
        case .macPrompt:
            (.macPrompts, "macPrompts")
        case .leaveField:
            (.leaveField, "leaveField")
        default:
            nil
        }
    }
}
