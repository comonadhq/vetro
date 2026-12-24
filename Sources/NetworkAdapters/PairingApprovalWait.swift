import Foundation

public struct PairingApprovalWait: Equatable, Sendable {
    public static let `default` = Self(seconds: TimeInterval(PairingTicket.defaultTTLSeconds) + 10, pingSeconds: 20)

    public let seconds: TimeInterval
    public let pingSeconds: TimeInterval

    public init(seconds: TimeInterval, pingSeconds: TimeInterval) {
        self.seconds = seconds
        self.pingSeconds = pingSeconds
    }
}
