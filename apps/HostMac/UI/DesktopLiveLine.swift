import SwiftUI

private let palette = KitPalette.standard

struct DesktopLiveLine: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let words = desktop.liveWords
            Text(verbatim: words ?? desktop.liveHint(on: mac))
                .foregroundStyle(words == nil ? palette.textSecondary.color : palette.textPrimary.color)
                .lineLimit(1)
                .truncationMode(words == nil ? .tail : .head)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 15))
        .accessibilityIdentifier("desktopAsk.live")
    }
}

extension DesktopAsk {
    var microphone: DesktopMicState {
        let ears = [draft, commands, talk.ear]
        if talk.closingSince != nil { return .waiting }
        if ears.contains(where: { $0.phase == .listening }) { return .open }
        if talk.isOn, talk.phone != nil, talk.hasListened, !holdsEar, stage.hasOpenMicrophone { return .open }
        return isListening ? .waiting : .off
    }

    var liveWords: String? {
        talk.heard.isEmpty ? nil : talk.heard
    }

    func liveHint(on mac: HostSessionController) -> String {
        if let message = audioInput?.silentMessage, microphone == .open { return message }
        let locale = mac.ask.services.preferences.locale
        if mac.ask.services.link.isPending, talk.isOn {
            let stop = DesktopVoiceCommands(locale).stop
            return "Answer the connected tool first" + (microphone == .open ? ", or say “\(stop)”" : "")
        }
        if commands.isRecording {
            let phrases = DesktopVoiceCommands(locale)
            return "Say “\(isPaused ? phrases.resume : phrases.pause)” or “\(phrases.stop)”"
        }
        if draft.isRecording {
            return waitingForWake ? "Say “Hey Vetro”" : draft.phase == .finishing ? "One moment…" : draftHint
        }
        switch stage {
        case .off, .starting: return "Getting ready…"
        case .asking, .held: return stage.title
        case .speaking: return "Speaking. Say “stop” or a new request"
        case .thinking: return "Looking…"
        case .acting: return "Doing it. Say “stop” to end after this step"
        case .review: return "Say “no, …” to change it"
        case .listening, .hearing: return listeningHint(in: locale)
        }
    }

    private func listeningHint(in locale: Locale) -> String {
        #if VETRO_WORD_LINE
            if let phone = talk.phone { return "Listening through \(phone)" }
        #endif
        if !spokenChoices.isEmpty { return "Say “the first one”" }
        let examples = SpokenExamples(locale).examples.dropFirst(talk.conversation.turns.isEmpty ? 0 : 1)
        return examples.first.map { "Listening. Try “\($0)”" } ?? "Listening"
    }

    private var draftHint: String {
        switch stage {
        case .asking: stage.title
        default: draft.phase == .listening ? "Listening" : "Getting ready…"
        }
    }
}
