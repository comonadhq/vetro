import Foundation

/// The days left before the key of a tailnet node expires, shown from 14 days before expiry.
public struct TailnetExpiryHint: Equatable, Sendable {
    private static let window: TimeInterval = 14 * 86400

    public let daysLeft: Int

    /// `nil` when the key has no expiry, already expired, or expires more than 14 days after `now`.
    public init?(keyExpiry: Date?, now: Date) {
        guard let secondsLeft = keyExpiry?.timeIntervalSince(now), secondsLeft > 0, secondsLeft <= Self.window else {
            return nil
        }
        daysLeft = max(1, Int((secondsLeft / 86400).rounded()))
    }
}
