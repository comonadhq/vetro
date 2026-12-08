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
