import Foundation

public struct DisplayFrameFence: Equatable, Sendable {
    public static let open = Self(requiredAfterTimestampUs: 0)

    public private(set) var requiredAfterTimestampUs: UInt64

    public init(requiredAfterTimestampUs: UInt64 = 0) {
        self.requiredAfterTimestampUs = requiredAfterTimestampUs
    }

    public mutating func advance(to timestampUs: UInt64) {
        requiredAfterTimestampUs = max(requiredAfterTimestampUs, timestampUs)
    }

    public func isSatisfied(by frameTimestampUs: UInt64) -> Bool {
        requiredAfterTimestampUs == 0 || frameTimestampUs > requiredAfterTimestampUs
    }
}

public enum FrameFreshnessPolicy: Equatable, Sendable {
    case latest
    case waitForFresh(timeout: Duration, requireFresh: Bool)
}
