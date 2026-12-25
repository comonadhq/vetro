import Foundation

public enum ClientActivity: UInt8, CaseIterable, Equatable, Sendable {
    case foreground = 1
    case background = 2
    case privacyLocked = 3
}

public enum AudioSilenceReason: UInt8, CaseIterable, Equatable, Sendable {
    case notRequested = 1
    case clientInactive = 2
    case captureUnavailable = 3
    case permissionDenied = 4
}

public enum AudioStreamState: Equatable, Sendable {
    case streaming(codec: AudioCodec, sampleRateHz: UInt32, channelCount: UInt8)
    case silent(AudioSilenceReason)
}

public enum ClipboardPushResult: UInt8, CaseIterable, Equatable, Sendable {
    case applied = 1
    case viewOnly = 2
    case duplicate = 3
    case screenLocked = 4
}

public struct FrontmostAppBundleID: Equatable, Hashable, Sendable {
    public static let maxBytes = 256

    public let value: String

    public init(_ value: String) throws(ProtocolError) {
        guard !value.isEmpty, value.utf8.count <= Self.maxBytes else {
            throw .valueOutOfRange("frontmost app bundle ID length out of range")
        }
        let hasControlScalar = value.unicodeScalars.contains { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F
        }
        guard !hasControlScalar else {
            throw .valueOutOfRange("frontmost app bundle ID contains control characters")
        }
        self.value = value
    }
}
