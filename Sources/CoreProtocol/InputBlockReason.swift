public enum InputBlockReason: UInt8, CaseIterable, Equatable, Hashable, Sendable {
    case viewOnly = 1
    case accessibilityMissing = 2
    case screenRecordingMissing = 3
    case screenLocked = 4
    case passwordField = 5
    case sharingStopped = 6
}
