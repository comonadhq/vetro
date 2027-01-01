import CoreProtocol
import Foundation

enum DesktopVoiceEnd: Equatable {
    case quiet
    case silent(device: String, isPhone: Bool)
    case changedApp
    case wakeTime
    case timeUp
    case halted
    case closed(DesktopTarget.Block, isOver: Bool = false)
    #if VETRO_WORD_LINE
        case phoneLeft(String, instead: DictationMicrophone?)
    #endif

    var line: DesktopNoticeLine {
        switch self {
        case .quiet:
            DesktopNoticeLine(text: "Vetro stopped listening after 45 quiet seconds.", ways: [.talk("Talk Again")])
        case .silent(_, true):
            DesktopNoticeLine(
                text: "Your iPhone isn’t sending sound. Lock it and keep it still.", ways: [.talk("Try Again")]
            )
        case let .silent(device, false):
            DesktopNoticeLine(
                text: "Vetro hears nothing from \(device). Is it muted?", ways: [
                    .voiceSettings("Choose Microphone"),
                    .sound
                ]
            )
        case .changedApp:
            DesktopNoticeLine(
                text: "You changed the app, so Vetro stopped listening.", ways: [.talk("Talk Again")]
            )
        case .wakeTime:
            DesktopNoticeLine(
                text: "Vetro waited 2 minutes for “Hey Vetro” and stopped listening.", ways: [.talk("Talk Again")]
            )
        case .timeUp:
            DesktopNoticeLine(
                text: "Vetro listens for 2 minutes at most. Your words are in the bar.", ways: [.talk("Talk Again")]
            )
        case .halted: DesktopNoticeLine(text: "Stopped. Nothing more will run.", ways: [.talk("Talk Again")])
        case let .closed(.screenLocked, isOver):
            DesktopNoticeLine(
                text: "Vetro stopped listening when this Mac locked.", ways: isOver ? [.talk("Talk Again")] : []
            )
        case let .closed(.passwordField, isOver):
            DesktopNoticeLine(
                text: "Vetro stopped listening when a password field opened.",
                ways: isOver ? [.talk("Talk Again")] : []
            )
        case let .closed(block, _): DesktopNoticeLine(text: block.text, ways: block.way.map { [$0] } ?? [])
        #if VETRO_WORD_LINE
            case let .phoneLeft(phone, instead):
                DesktopNoticeLine(
                    text: "\(phone) stopped listening.",
                    ways: instead.map { [.microphone($0)] } ?? []
                )
        #endif
        }
    }

    init(leaving target: DesktopTarget) {
        self = switch target {
        case let .blocked(block) where block.closesEachWindow: .closed(block)
        case .blocked, .ready: .changedApp
        }
    }
}

private extension DesktopTarget.Block {
    var closesEachWindow: Bool {
        switch self {
        case .screenLocked, .passwordField, .viewOnly, .sharingStopped, .screenAccess, .accessibility: true
        case .askOff, .session, .oneApp, .noWindow, .question, .protected, .excluded: false
        }
    }
}

extension DesktopAsk {
    func endTalk(because end: DesktopVoiceEnd) {
        endTalk(telling: MacEar.End(end))
        talk.notice = .ended(end)
    }

    var deadMicrophone: DesktopVoiceEnd? {
        guard let input = audioInput, input.isDead(for: DesktopTalk.longestSilence) else { return nil }
        return .silent(device: input.name, isPhone: input.isPhone)
    }
}

private extension MacEar.End {
    init(_ end: DesktopVoiceEnd) {
        self = switch end {
        case .quiet: .quiet
        case .closed(.screenLocked, _): .locked
        case .closed(.passwordField, _): .passwordField
        case .closed(.viewOnly, _): .viewOnly
        case .halted: .stopped
        default: .lookAtMac
        }
    }
}
