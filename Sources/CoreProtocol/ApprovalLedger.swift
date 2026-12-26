import Foundation

public enum ApprovalRefusal: Error, Equatable, Sendable {
    case busy
    case tooMany
}

public enum ApprovalVerdict: Equatable, Sendable {
    case approved
    case denied
    case expired
    case wrongAnswer
    case answeredBefore
    case notOpen
}

public struct ApprovalLedger: Sendable {
    private var openChallenge: SingleUseChallenge?
    private var isAnswered = false
    private var asks = SlidingWindow(limit: 10, length: .seconds(60))

    public init() {}

    public var openRequestID: UUID? {
        openChallenge?.id
    }

    public mutating func open(
        _ request: ApprovalRequest,
        for holder: ChallengeHolder,
        at now: ContinuousClock.Instant
    ) throws(ApprovalRefusal) {
        guard openChallenge == nil else {
            throw .busy
        }
        guard asks.placesLeft(at: now) > 0 else {
            throw .tooMany
        }
        asks.use(at: now)
        isAnswered = false
        openChallenge = SingleUseChallenge(
            id: request.id,
            nonce: request.nonce,
            holder: holder,
            issuedAt: now,
            lifetime: .seconds(Int64(request.secondsLeft))
        )
    }

    public mutating func take(
        _ answer: ApprovalAnswer,
        from holder: ChallengeHolder,
        at now: ContinuousClock.Instant
    ) -> ApprovalVerdict {
        guard let challenge = openChallenge, challenge.id == answer.id else {
            return .notOpen
        }
        guard !isAnswered else {
            return .answeredBefore
        }
        isAnswered = true
        guard challenge.matches(id: answer.id, nonce: answer.nonce, from: holder) else {
            return .wrongAnswer
        }
        guard challenge.isAlive(at: now) else {
            return .expired
        }
        return switch answer.decision {
        case .approved: .approved
        case .denied: .denied
        }
    }

    public mutating func close(_ id: UUID) {
        if openRequestID == id {
            openChallenge = nil
        }
    }
}
