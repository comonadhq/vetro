import Commander
import SwiftUI

private let palette = KitPalette.standard

struct DesktopStageStrip: View {
    enum Part: CaseIterable {
        case listen, think, review, act

        var title: String {
            switch self {
            case .listen: "Listen"
            case .think: "Think"
            case .review: "Review"
            case .act: "Act"
            }
        }
    }

    let stage: DesktopTalk.Stage

    var body: some View {
        HStack(alignment: .top, spacing: 5) {
            ForEach(Part.allCases, id: \.self) { part in
                VStack(spacing: 4) {
                    LeanBar().fill(color(part)).frame(height: 5)
                    Text(verbatim: part.title)
                        .font(.callout.weight(part == active ? .semibold : .medium))
                        .foregroundStyle(part == active ? palette.textPrimary.color : palette.textSecondary.color)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stage.title)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("desktopAsk.stage")
    }

    private var active: Part? {
        switch stage {
        case .off, .speaking, .starting, .asking, .held: nil
        case .listening, .hearing: .listen
        case .thinking: .think
        case .review: .review
        case .acting: .act
        }
    }

    private func color(_ part: Part) -> Color {
        guard part == active else { return palette.divider.color }
        return part == .review ? KitTone.copper.color : KitTone.cobalt.color
    }
}

private struct LeanBar: Shape {
    func path(in rect: CGRect) -> Path {
        let lean = min(rect.width / 4, rect.height * tan(25.9 * .pi / 180))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + lean, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - lean, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

extension DesktopTalk.Stage {
    var title: String {
        switch self {
        case .off: "Microphone off"
        case .starting: "Starting the microphone"
        case .asking: "macOS asks for the microphone. Click Allow."
        case .held: "Waiting for a window that Vetro can use"
        case .listening: "Listening"
        case .hearing: "Hearing you"
        case .thinking: "Looking for the step"
        case .review: "Waiting for your approval"
        case .acting: "Doing the step"
        case .speaking: "Speaking"
        }
    }
}

struct DesktopTalkView: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    private var talk: DesktopTalk { desktop.talk }
    private var shown: ArraySlice<Conversation.Turn> { talk.conversation.turns.suffix(desktop.phase == .idle ? 4 : 2) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if talk.isOn { DesktopStageStrip(stage: desktop.stage) }
            if !shown.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(shown) { turn in
                        DesktopTurnRow(turn: turn, undo: turn.id == undoable ? { undo() } : nil)
                    }
                }
            }
            if talk.notice == .noPicture {
                AskScreenNotice(mac: mac, line: mac.askNoPictureLine)
            } else if let notice = talk.notice {
                DesktopNoticeRow(mac: mac, desktop: desktop, notice: notice)
            }
            if talk.isOn, desktop.phase == .idle, shown.isEmpty { DesktopTalkIdeas(mac: mac, desktop: desktop) }
        }
    }
}

extension DesktopTalkView {
    private var undoable: Conversation.Turn.ID? {
        if case .window(_, true) = desktop.phase { return nil }
        return desktop.isBusy ? nil : talk.undoableTurn
    }

    private func undo() {
        let hand = DesktopHand()
        Task { await desktop.undoLastAction(on: mac, hand: hand) }
    }
}

struct DesktopTalkLine: View {
    let desktop: DesktopAsk

    private var talk: DesktopTalk { desktop.talk }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: desktop.stage == .speaking ? "speaker.wave.2.fill" : "waveform")
                .foregroundStyle(KitTone.cobalt.color)
                .accessibilityHidden(true)
            if talk.heard.isEmpty {
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    Text(verbatim: hint).foregroundStyle(palette.textSecondary.color)
                }
            } else {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: talk.heard).font(.title3).lineLimit(3).truncationMode(.head)
                        .accessibilityIdentifier("desktopAsk.heard")
                    if let grounding = talk.grounding {
                        Label(grounding.subtitle, systemImage: "scope")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.textAction.color)
                            .lineLimit(1)
                            .accessibilityIdentifier("desktopAsk.grounding")
                    }
                }
            }
            Spacer(minLength: 8)
            if let input = desktop.audioInput, talk.ear.phase == .listening {
                DesktopVoiceMeter(input: input).id(ObjectIdentifier(input))
            }
        }
        .padding(12)
        .background(KitTone.cobalt.color.opacity(0.07), in: .rect(cornerRadius: KitRadius.outer))
    }

    private var hint: String {
        if let message = desktop.audioInput?.silentMessage { return message }
        return switch desktop.stage {
        case .starting, .off: "Starting the microphone…"
        case .asking: desktop.stage.title
        case .held: "Vetro listens again in a window that it can use."
        case .speaking: "Speaking. Say “stop” or a new request."
        case .thinking: "One moment…"
        case .acting: "Doing the step. Say “stop” to end after it."
        case .review: "Say “no, …” to change it, or “stop”."
        case .listening, .hearing:
            desktop.spokenChoices.isEmpty ? "Say what to do on this Mac." : "Say “the first one” or a new request."
        }
    }
}

struct DesktopTurnRow: View {
    let turn: Conversation.Turn
    var undo: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: turn.said)
                    .font(turn.understood == nil ? .callout.weight(.medium) : .callout)
                    .foregroundStyle(turn.understood == nil ? palette.textPrimary.color : palette.textSecondary.color)
                    .lineLimit(2)
                if let understood = turn.understood {
                    Label(understood, systemImage: "arrow.turn.down.right")
                        .font(.callout.weight(.medium)).foregroundStyle(palette.textPrimary.color).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            if let result = turn.result {
                Label(result.title, systemImage: result.symbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(result == .unconfirmed ? palette.textCaution.color : palette.textSecondary.color)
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
}

struct DesktopTalkIdeas: View {
    let mac: HostSessionController
    let desktop: DesktopAsk

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Try saying").font(.callout.weight(.semibold)).foregroundStyle(palette.textPrimary.color)
            ForEach(ideas, id: \.self) { idea in
                Text(verbatim: "“\(idea)”").font(.callout)
            }
        }
    }

    private var ideas: [String] {
        let front = mac.frontmostAppObserver.frontApp()?.app.bundleID.value
        let own = mac.ask.services.skills.book.skills.first { skill in skill.apps.contains { $0.bundleID == front } }
        let skill = own?.tasks.first?.example
        return ["Open Notes and put it on the left", "Now open Calendar on the right"] + [skill].compactMap(\.self)
            + ["Note down buy train tickets"]
    }
}
