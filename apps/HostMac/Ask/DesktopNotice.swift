import Commander

struct DesktopNoticeLine: Equatable {
    var text: String
    var ways: [DesktopWayOut] = []
    var percent: Int?
}

extension DesktopTalk {
    enum Notice: Equatable {
        case approveByHand
        case question(FollowUp.Question)
        case missed(String)
        case notByHand
        case noPicture
        case blocked(DesktopTarget.Block)
        case fault(DesktopVoiceFault)
        case ended(DesktopVoiceEnd)
        case sayAgain
        case ready
        case toolWaits
        case afterStep

        var text: String { line(DesktopSpeech.Files()).text }

        var isAboutVoice: Bool {
            switch self {
            case .blocked, .fault, .ended, .ready: true
            case .approveByHand, .question, .missed, .notByHand, .noPicture, .sayAgain, .toolWaits, .afterStep: false
            }
        }

        var symbol: String {
            switch self {
            case .approveByHand: "hand.tap"
            case .ready: "checkmark.circle"
            case .fault(.speechFile), .fault(.unknownLanguage(true)): "arrow.down.circle"
            case .fault(.refused), .fault(.noMicrophone), .fault(.microphoneFailed), .fault(.lost), .ended: "mic.slash"
            case .question, .missed, .notByHand, .noPicture, .blocked, .fault, .sayAgain, .toolWaits, .afterStep:
                "exclamationmark.bubble"
            }
        }

        func line(_ files: DesktopSpeech.Files) -> DesktopNoticeLine {
            switch self {
            case .approveByHand:
                DesktopNoticeLine(text: "A voice cannot approve. Click the copper button or press ⌃⇧↩.")
            case let .question(question): DesktopNoticeLine(text: question.text)
            case let .missed(reason): DesktopNoticeLine(text: reason)
            case .notByHand:
                DesktopNoticeLine(
                    text: "Another program sent that click. Use the mouse, the trackpad or the keyboard of this Mac."
                )
            case .noPicture: DesktopNoticeLine(text: "macOS gave Vetro no picture of this window.")
            case let .blocked(block): DesktopNoticeLine(text: block.text, ways: block.way.map { [$0] } ?? [])
            case let .fault(fault): fault.line(files)
            case let .ended(end): end.line
            case .sayAgain: DesktopNoticeLine(text: "The app changed. Say it again.")
            case .ready: DesktopNoticeLine(text: "Ready.", ways: [.talk("Talk")])
            case .toolWaits:
                DesktopNoticeLine(text: "A connected tool waits for your answer. Answer it first, then talk.")
            case .afterStep: DesktopNoticeLine(text: "Vetro listens again after this step.")
            }
        }
    }
}

extension DesktopAsk {
    func noticeLine(on mac: HostSessionController) -> DesktopNoticeLine? {
        talk.notice?.line(mac.ask.services.preferences.speech.files)
    }
}
