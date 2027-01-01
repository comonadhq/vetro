import Foundation
import VetroLocalModel

enum DesktopVoiceFault: Equatable {
    case speechFile(String)
    case unknownLanguage(knownToWhisper: Bool)
    case speechNotReady
    case refused
    case noMicrophone
    case lost(MicrophoneChoices.Missing, instead: DictationMicrophone?)
    case microphoneFailed
    case broke

    init?(_ error: DictationBackendError, locale: Locale, microphones: MicrophoneChoices) {
        switch error {
        case .cancelled: return nil
        case .permissionDenied: self = .refused
        case .unsupportedLocale:
            let code = locale.language.languageCode?.identifier ?? ""
            self = .unknownLanguage(knownToWhisper: OfflineSpeech.supports(code))
        case let .needsDownload(name): self = .speechFile(name)
        case .onDeviceAssetUnavailable: self = .speechNotReady
        case .audioEngineFailed where microphones.isEmpty: self = .noMicrophone
        case .audioEngineFailed:
            self = microphones.missing.map { .lost($0, instead: microphones.automaticDevice) } ?? .microphoneFailed
        case .analyzerFailed, .ended: self = .broke
        }
    }
}

extension DesktopVoiceFault {
    func line(_ files: DesktopSpeech.Files) -> DesktopNoticeLine {
        switch self {
        case let .speechFile(name): Self.speechFile(name, files.language)
        case .unknownLanguage(true): Self.whisperFile(files.whisper)
        case .unknownLanguage(false):
            DesktopNoticeLine(
                text: "Vetro doesn’t know this speech language. Choose a different one.",
                ways: [.voiceSettings("Choose Language")]
            )
        case .speechNotReady:
            DesktopNoticeLine(text: "Speech isn’t ready on this Mac. Wait a moment.", ways: [.talk("Try Again")])
        case .refused:
            DesktopNoticeLine(
                text: "Vetro can’t use the microphone. Turn on Vetro for Mac in Privacy & Security, Microphone.",
                ways: [.microphoneAccess]
            )
        case .noMicrophone: Self.noMicrophoneLine
        case let .lost(missing, instead):
            DesktopNoticeLine(
                text: missing.title + (missing.isPhone ? ". Lock it and keep it near this Mac." : "."),
                ways: (instead.map { [.microphone($0)] } ?? []) + [.talk("Try Again")]
            )
        case .microphoneFailed:
            DesktopNoticeLine(text: "The microphone didn’t start. Check it in Sound settings.", ways: [.sound])
        case .broke:
            DesktopNoticeLine(text: "Vetro stopped listening because of a fault.", ways: [.talk("Talk Again")])
        }
    }

    #if VETRO_WORD_LINE
        private static let noMicrophoneLine = DesktopNoticeLine(
            text: "This Mac has no microphone. On your iPhone, open Vetro and tap Use as Microphone.",
            ways: [.voiceSettings("Other Ways")]
        )
    #else
        private static let noMicrophoneLine = DesktopNoticeLine(
            text: "This Mac has no microphone. Your iPhone can be one. Lock it and stand it on its side near this "
                + "Mac with its cameras toward you.",
            ways: [.talk("Try Again")]
        )
    #endif

    private static func speechFile(_ name: String, _ status: DesktopLanguageSetup.Status) -> DesktopNoticeLine {
        let title = DictationLanguages.title(of: name)
        return switch status {
        case let .downloading(_, percent):
            DesktopNoticeLine(
                text: "Getting \(title) speech from Apple. You can type in the meantime.",
                ways: [.cancelDownload(.apple)],
                percent: percent
            )
        case .ready: DesktopNoticeLine(text: "Ready.", ways: [.talk("Talk")])
        case .failed:
            DesktopNoticeLine(
                text: "The \(title) speech file didn’t arrive. Check the network.", ways: [.speechFile("Try Again")]
            )
        case .checking, .missing, .unavailable:
            DesktopNoticeLine(
                text: "Vetro needs the \(title) speech file from Apple. You can type in the meantime.",
                ways: [.speechFile("Download")]
            )
        }
    }

    private static func whisperFile(_ whisper: DesktopSpeech.Whisper) -> DesktopNoticeLine {
        switch whisper {
        case .absent:
            DesktopNoticeLine(
                text: "Apple Speech doesn’t know this language. Whisper Base does. It is a download of "
                    + "\(DesktopSpeech.size) from Hugging Face.",
                ways: [.whisperFile("Download")]
            )
        case let .downloading(percent):
            DesktopNoticeLine(
                text: "Getting Whisper Base. You can type in the meantime.",
                ways: [.cancelDownload(.whisper)],
                percent: percent
            )
        case .ready: DesktopNoticeLine(text: "Ready.", ways: [.talkWithWhisper])
        case let .failed(reason): DesktopNoticeLine(text: reason, ways: [.whisperFile("Try Again")])
        }
    }
}
