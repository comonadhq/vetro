import Foundation

public enum ApprovalCardPhase: Equatable, Sendable {
    case asking
    case checkingPerson
    case queued(ApprovalDecision)
    case waitingForMac(ApprovalDecision)
    case ended(ApprovalEnd)
    case unknownResult

    public var isOver: Bool {
        switch self {
        case .ended, .unknownResult: true
        case .asking, .checkingPerson, .queued, .waitingForMac: false
        }
    }
}

public struct ApprovalCard: Equatable, Identifiable, Sendable {
    public let request: ApprovalRequest
    public let endsAt: ContinuousClock.Instant
    public fileprivate(set) var phase = ApprovalCardPhase.asking
    public fileprivate(set) var isRead = false

    fileprivate init(_ request: ApprovalRequest, endsAt: ContinuousClock.Instant) {
        self.request = request
        self.endsAt = endsAt
    }

    public var id: UUID {
        request.id
    }

    public func isInTime(at now: ContinuousClock.Instant) -> Bool {
        now < endsAt
    }
}

public struct ApprovalInbox: Equatable, Sendable {
    private static let secondsOnTheWay = 2

    public private(set) var shown: ApprovalCard?
    private var next: ApprovalCard?

    public init() {}

    public var hasNext: Bool {
        next != nil
    }

    public var isWaitingForAnswer: Bool {
        hasNext || shown?.phase == .asking
    }

    public var openIDs: Set<UUID> {
        Set([shown, next].compactMap(\.self).filter { !$0.phase.isOver }.map(\.id))
    }

    public mutating func receive(_ request: ApprovalRequest, at now: ContinuousClock.Instant) {
        let seconds = max(1, Int(request.secondsLeft) - Self.secondsOnTheWay)
        let card = ApprovalCard(request, endsAt: now + .seconds(seconds))
        if shown == nil {
            shown = card
        } else if shown?.id != request.id {
            next = card
        }
    }

    public mutating func noteEndWasSeen(of id: UUID) {
        if shown?.id == id {
            shown?.isRead = true
        }
    }

    public mutating func startCheck(of id: UUID, at now: ContinuousClock.Instant) -> ApprovalRequest? {
        guard let card = shown, card.id == id, card.phase == .asking, card.isRead, card.isInTime(at: now) else {
            return nil
        }
        shown?.phase = .checkingPerson
        return card.request
    }

    public mutating func returnToAsking(_ id: UUID) {
        if shown?.id == id, shown?.phase == .checkingPerson {
            shown?.phase = .asking
        }
    }

    public mutating func prepareAnswer(
        to id: UUID,
        _ decision: ApprovalDecision,
        at now: ContinuousClock.Instant
    ) -> ApprovalAnswer? {
        guard let card = shown, card.id == id, card.isInTime(at: now) else {
            return nil
        }
        let expected: [ApprovalCardPhase] = switch decision {
        case .approved: [.checkingPerson]
        case .denied: [.asking, .checkingPerson]
        }
        guard expected.contains(card.phase) else {
            return nil
        }
        shown?.phase = .queued(decision)
        return try? ApprovalAnswer(id: id, nonce: card.request.nonce, decision: decision)
    }

    public mutating func startSending(_ id: UUID, at now: ContinuousClock.Instant) -> Bool {
        passTime(to: now)
        guard shown?.id == id, case let .queued(decision) = shown?.phase else {
            return false
        }
        shown?.phase = .waitingForMac(decision)
        return true
    }

    public mutating func receiveEnd(of id: UUID, _ end: ApprovalEnd) {
        if next?.id == id {
            next = nil
        } else if shown?.id == id, shown?.phase.isOver == false {
            shown?.phase = .ended(end)
        }
    }

    public mutating func passTime(to now: ContinuousClock.Instant) {
        if let waiting = next, !waiting.isInTime(at: now) {
            next = nil
        }
        guard let card = shown, !card.isInTime(at: now) else {
            return
        }
        switch card.phase {
        case .asking, .checkingPerson, .queued: shown?.phase = .ended(.expired)
        case .waitingForMac, .ended, .unknownResult: break
        }
    }

    public mutating func endSession() {
        next = nil
        switch shown?.phase {
        case .asking, .checkingPerson, .queued: shown?.phase = .ended(.withdrawn)
        case .waitingForMac(.denied): shown?.phase = .ended(.denied)
        case .waitingForMac(.approved): shown?.phase = .unknownResult
        case .ended, .unknownResult, nil: break
        }
    }

    public mutating func close(_ id: UUID, at now: ContinuousClock.Instant) {
        guard shown?.id == id, shown?.phase.isOver == true else {
            return
        }
        passTime(to: now)
        shown = next
        next = nil
    }
}
