import Commander
import SwiftUI

private let palette = KitPalette.standard

extension DesktopTalk.Stage {
    var title: String {
        switch self {
        case .off: "Microphone off"
        case .starting: "Getting ready…"
        case .asking: "macOS asks for the microphone. Click Allow."
        case .held: "Waiting for a window that Vetro can use"
        case .listening: "Listening"
        case .hearing: "Hearing you"
        case .thinking: "Looking…"
        case .review: "Waiting for your hand"
        case .acting: "Doing it…"
        case .speaking: "Speaking"
        }
    }

    var hasOpenMicrophone: Bool {
        switch self {
        case .off, .starting, .asking, .held: false
        case .listening, .hearing, .thinking, .review, .acting, .speaking: true
        }
    }
}

struct DesktopTalkView: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    private var talk: DesktopTalk { desktop.talk }
    private var shown: ArraySlice<Conversation.Turn> {
        let finished = talk.conversation.turns.filter { $0.result != nil }
        return finished.suffix(desktop.phase == .idle ? 2 : 1)
    }

    var body: some View {
        ForEach(shown) { turn in
            DesktopTurnRow(
                title: turn.understood ?? CapabilityCall(turn.said, apps: talk.apps)?.title ?? "“\(turn.said)”",
                result: turn.result,
                undo: turn.id == undoable ? { undo() } : nil
            )
        }
        if talk.notice == .noPicture {
            AskScreenNotice(mac: mac, line: mac.askNoPictureLine)
        } else if let notice = talk.notice {
            DesktopNoticeRow(mac: mac, desktop: desktop, notice: notice)
        }
        if let grounding = talk.grounding, !talk.heard.isEmpty {
            Label(grounding.subtitle, systemImage: "scope")
                .font(.callout)
                .foregroundStyle(palette.textAction.color)
                .lineLimit(1)
                .accessibilityIdentifier("desktopAsk.grounding")
        }
        if talk.isOn, desktop.phase == .idle {
            if talk.conversation.turns.isEmpty, talk.notice == nil {
                DesktopTalkIdeas(mac: mac, desktop: desktop)
            }
            DesktopEscapeHint(keys: desktop.escapeKeys(isBarKey: mac.ask.services.panel.bar.isKey))
        }
    }

    private var undoable: Conversation.Turn.ID? {
        if case .window(_, true) = desktop.phase { return nil }
        return desktop.isBusy || mac.ask.services.assistant.showOnly ? nil : talk.undoableTurn
    }

    private func undo() {
        let hand = DesktopHand()
        Task { await desktop.undoLastAction(on: mac, hand: hand) }
    }
}

struct DesktopTurnRow: View {
    let title: String
    let result: Conversation.Result?
    var undo: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: title)
                .font(.body.weight(.medium))
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(2)
            Spacer(minLength: 8)
            if let result {
                Label(result.title, systemImage: result.symbol)
                    .font(.callout)
                    .foregroundStyle(result.tone.color)
                    .fixedSize()
            }
            if let undo {
                Button("Undo", action: undo)
                    .buttonStyle(.kit())
                    .help("⌃⌥Z")
                    .accessibilityHint("Or press Control Option Z")
                    .accessibilityIdentifier("desktopAsk.undo")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

extension Conversation.Result {
    var title: String {
        switch self {
        case .done: "Done"
        case .unconfirmed: "Check the app"
        case .shown: "Shown"
        case .changed: "Changed"
        case .stopped: "Stopped"
        case .missed: "Not done"
        }
    }

    var symbol: String {
        switch self {
        case .done: "checkmark.circle.fill"
        case .unconfirmed: "exclamationmark.circle"
        case .shown: "scope"
        case .changed: "arrow.triangle.2.circlepath"
        case .stopped: "stop.circle"
        case .missed: "xmark.circle"
        }
    }

    var tone: KitTone {
        switch self {
        case .done: palette.textReady
        case .unconfirmed: palette.textCaution
        case .shown, .changed, .stopped, .missed: palette.textSecondary
        }
    }
}

struct DesktopTalkIdeas: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    var body: some View {
        let speech = SpokenExamples(mac.ask.services.preferences.locale)
        VStack(alignment: .leading, spacing: 10) {
            if let limit = speech.limit {
                Text(verbatim: limit)
                    .foregroundStyle(palette.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Switch to English") { Task { await desktop.take(.speakEnglish, on: mac) } }
                    .buttonStyle(.kit())
                    .accessibilityIdentifier("desktopAsk.english")
            }
            if !speech.examples.isEmpty {
                Text("Say, for example").font(.callout).foregroundStyle(palette.textSecondary.color)
                ForEach(speech.examples, id: \.self) { example in
                    Text(verbatim: "“\(example)”").kitType(.question)
                }
            }
            if mac.ask.services.shortcut.selection == .off { DesktopKeyOffer(mac: mac) }
        }
    }
}
