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

#if os(iOS)
    extension DictationCancellationReason {
        var sentence: LocalizedStringResource {
            switch self {
            case .viewOnly: ControlRefusal.text
            case .permissionLost: DictationBackendError.permissionDenied.userMessage
            case .assetUnavailable: DictationBackendError.onDeviceAssetUnavailable.userMessage
            case .unsupportedLocale: DictationBackendError.unsupportedLocale.userMessage
            case .audioUnavailable: DictationBackendError.analyzerFailed("").userMessage
            case .userStopped, .backgrounded, .privacyLocked, .unfocused, .disconnected: ""
            }
        }
    }
#endif

enum ClientDictationBanner: Equatable, Sendable {
    case localized(LocalizedStringResource)
    case verbatim(String)
}

enum ClientDictationState: Equatable, Sendable {
    case idle
    case preparing
    case listening(volatileText: String)
    case finalizing
    case failed(DictationBackendError)

    var isActive: Bool {
        switch self {
        case .preparing, .listening, .finalizing:
            true
        case .idle, .failed:
            false
        }
    }

    var banner: ClientDictationBanner? {
        switch self {
        case .idle:
            nil
        case .preparing:
            .localized("Preparing on-device dictation…")
        case let .listening(volatileText):
            if volatileText.isEmpty {
                .localized("Listening on device…")
            } else {
                .verbatim(volatileText)
            }
        case .finalizing:
            .localized("Finishing dictation…")
        case let .failed(error):
            .localized(error.userMessage)
        }
    }

    var bannerText: String? {
        switch banner {
        case nil:
            nil
        case let .localized(resource):
            String(localized: resource)
        case let .verbatim(text):
            text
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
