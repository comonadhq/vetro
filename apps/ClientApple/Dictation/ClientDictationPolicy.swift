import CoreProtocol
import Foundation

enum DictationCancellationReason: Equatable, Sendable {
    case userStopped
    case viewOnly
    case backgrounded
    case privacyLocked
    case unfocused
    case permissionLost
    case disconnected
    case assetUnavailable
    case unsupportedLocale
    case audioUnavailable
}

enum ClientDictationState: Equatable, Sendable {
    case idle
    case preparing
    case listening(volatileText: String)
    case finalizing
    case failed(String)

    var isActive: Bool {
        switch self {
        case .preparing, .listening, .finalizing:
            true
        case .idle, .failed:
            false
        }
    }

    var bannerText: String? {
        switch self {
        case .idle:
            nil
        case .preparing:
            "Preparing on-device dictation…"
        case let .listening(volatileText):
            volatileText.isEmpty ? "Listening on device…" : volatileText
        case .finalizing:
            "Finishing dictation…"
        case let .failed(message):
            message
        }
    }
}

struct ClientDictationPolicy: Equatable, Sendable {
    let isConnected: Bool
    let isEffectiveInputEnabled: Bool
    let isSceneActive: Bool
    let isPrivacyLocked: Bool
    let isWorkspaceFocused: Bool

    var blockingReason: DictationCancellationReason? {
        if !isConnected {
            return .disconnected
        }
        if isPrivacyLocked {
            return .privacyLocked
        }
        if !isSceneActive {
            return .backgrounded
        }
        if !isEffectiveInputEnabled {
            return .viewOnly
        }
        if !isWorkspaceFocused {
            return .unfocused
        }
        return nil
    }

    var canDictate: Bool {
        blockingReason == nil
    }
}
