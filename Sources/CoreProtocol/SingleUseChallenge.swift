import Foundation

public struct ChallengeHolder: Equatable, Sendable {
    public let sessionID: UUID
    public let peerKeyHex: String

    public init(sessionID: UUID, peerKeyHex: String) {
        self.sessionID = sessionID
        self.peerKeyHex = peerKeyHex
    }
}

public struct SingleUseChallenge: Equatable, Sendable {
    public let id: UUID
    public let nonce: Data
    public let holder: ChallengeHolder
    public let issuedAt: ContinuousClock.Instant
    public let lifetime: Duration

    public init(
        id: UUID,
        nonce: Data,
        holder: ChallengeHolder,
        issuedAt: ContinuousClock.Instant,
        lifetime: Duration
    ) {
        self.id = id
        self.nonce = nonce
        self.holder = holder
        self.issuedAt = issuedAt
        self.lifetime = lifetime
    }

    public func isAlive(at now: ContinuousClock.Instant) -> Bool {
        now - issuedAt <= lifetime
    }

    public func matches(id: UUID, nonce: Data, from holder: ChallengeHolder) -> Bool {
        self.id == id && self.holder == holder && Self.isEqualInConstantTime(self.nonce, nonce)
    }

    private static func isEqualInConstantTime(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else {
            return false
        }
        return zip(lhs, rhs).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }
}
