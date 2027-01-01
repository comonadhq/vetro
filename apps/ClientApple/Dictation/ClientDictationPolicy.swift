import CoreProtocol
import Foundation

enum DictationCancellationReason: Equatable, Sendable {
    case userStopped
    case viewOnly
    case blocked
    case passwordField
    case backgrounded
    case privacyLocked
    case unfocused
    case permissionLost
    case disconnected
    case assetUnavailable
    case unsupportedLocale
    case audioUnavailable
    case microphoneChanged
    case microphoneTaken
    case quiet
    case lateWords
    case heardNothing

    var asksForATap: Bool {
        switch self {
        case .microphoneChanged, .microphoneTaken, .audioUnavailable, .heardNothing: true
        case .userStopped, .viewOnly, .blocked, .passwordField, .backgrounded, .privacyLocked, .unfocused,
             .permissionLost, .disconnected, .assetUnavailable, .unsupportedLocale, .quiet, .lateWords: false
        }
    }

    var isNews: Bool {
        switch self {
        case .backgrounded, .unfocused, .quiet, .heardNothing: true
        case .userStopped, .viewOnly, .blocked, .passwordField, .privacyLocked, .permissionLost, .disconnected,
             .assetUnavailable, .unsupportedLocale, .audioUnavailable, .microphoneChanged, .microphoneTaken,
             .lateWords: false
        }
    }

    var keepsLastWords: Bool {
        switch self {
        case .microphoneChanged, .microphoneTaken, .quiet: true
        case .userStopped, .viewOnly, .blocked, .passwordField, .backgrounded, .privacyLocked, .unfocused,
             .permissionLost, .disconnected, .assetUnavailable, .unsupportedLocale, .audioUnavailable,
             .lateWords, .heardNothing: false
        }
    }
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
            case .passwordField: "Vetro does not listen in a password field. Type it instead."
            case .microphoneChanged: "The microphone changed. Tap to go on."
            case .quiet: "Stopped after 45 quiet seconds."
            case .heardNothing: "Vetro heard nothing. Tap to try again."
            case .backgrounded, .privacyLocked: "You left Vetro, so it stopped listening."
            case .unfocused: "A page covered the Mac, so Vetro stopped listening."
            case .lateWords: "Vetro missed the last words. Check your text."
            case .microphoneTaken: "A call or another app took the microphone. Tap to go on."
            case .userStopped, .blocked, .disconnected: ""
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

    var isMicrophoneOpen: Bool {
        if case .listening = self { true } else { false }
    }

    var banner: ClientDictationBanner? {
        switch self {
        case .idle:
            nil
        case .preparing:
            .localized("Starting the microphone…")
        case let .listening(volatileText):
            if volatileText.isEmpty {
                .localized("Say what to type.")
            } else {
                .verbatim(volatileText)
            }
        case .finalizing:
            .localized("One moment…")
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
    let block: InputBlockReason?
    let isPasswordField: Bool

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
        if block != nil {
            return .blocked
        }
        if isPasswordField {
            return .passwordField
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
