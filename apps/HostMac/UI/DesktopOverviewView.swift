import AskEngine
import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct DesktopOverview {
    let isQuestion: Bool
    let isPartial: Bool
    let total: Int
    let counts: [AskTargetKind: Int]
    let switchesOn: Int
    let switchesOff: Int

    init(reading: ScreenReading, controls: [ScreenControl]) {
        isQuestion = reading.isQuestion
        isPartial = !reading.isComplete || reading.controls.count != controls.count
        total = controls.count
        counts = Dictionary(grouping: controls, by: \.kind).mapValues(\.count)
        switchesOn = controls.count { $0.kind == .onOffSwitch && $0.isOn == true }
        switchesOff = controls.count { $0.kind == .onOffSwitch && $0.isOn == false }
    }

    var heading: String {
        let area = isQuestion ? "the open dialog" : "this window"
        return total == 1 ? "1 control in \(area)" : "\(total) controls in \(area)"
    }
}

struct DesktopOverviewView: View {
    let overview: DesktopOverview
    let answer: WindowAnswer
    @Binding var kind: AskTargetKind?
    @Binding var question: String
    let readingAnswer: Bool
    let toggleSpeech: () -> Void
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(overview.heading, systemImage: overview.isQuestion ? "questionmark.bubble" : "macwindow")
                    .font(.headline)
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise", action: refresh)
                    .help("Check the front window again")
                    .disabled(question.utf8.count > AskWireLimits.maxRequestBytes)
                    .accessibilityIdentifier("desktopAsk.refresh")
            }
            HStack {
                TextField("Ask about controls or filter by name", text: $question)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("desktopAsk.question")
                if !question.isEmpty {
                    Button("Clear Question", systemImage: "xmark.circle.fill") { question = "" }
                        .buttonStyle(.plain).labelStyle(.iconOnly)
                }
            }
            if overview.isPartial {
                Text("Vetro could only read part of this window. Some controls may be missing.")
                    .foregroundStyle(palette.textSecondary.color)
            }
            if question.isEmpty, overview.switchesOn + overview.switchesOff > 0 {
                Text("Switches on \(overview.switchesOn) · Off \(overview.switchesOff)")
                    .foregroundStyle(palette.textSecondary.color)
            }
            Picker("Show", selection: $kind) {
                Text("All controls").tag(AskTargetKind?.none)
                ForEach(AskTargetKind.allCases, id: \.self) { group in
                    if let count = overview.counts[group] {
                        Text("\(group.pluralName) (\(count))").tag(Optional(group))
                    }
                }
            }
            .accessibilityIdentifier("desktopAsk.controlKind")
            if let summary = answer.summary {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: summary).font(.body.weight(.medium))
                        .accessibilityIdentifier("desktopAsk.answer")
                    Spacer(minLength: 8)
                    Button(
                        readingAnswer ? "Stop Reading" : "Read Answer Aloud",
                        systemImage: readingAnswer ? "stop.circle.fill" : "speaker.wave.2",
                        action: toggleSpeech
                    )
                    .labelStyle(.iconOnly)
                    .help(readingAnswer ? "Stop reading" : "Read the answer through the Mac speakers")
                    .accessibilityIdentifier("desktopAsk.read")
                }
                if answer.unknownStates > 0 {
                    Text("Switches with unknown state: \(answer.unknownStates)")
                        .foregroundStyle(palette.textSecondary.color)
                }
            }
        }
    }
}

private extension AskTargetKind {
    var pluralName: String {
        switch self {
        case .button: "Buttons"
        case .field: "Text fields"
        case .link: "Links"
        case .tab: "Tabs"
        case .menu: "Menus"
        case .onOffSwitch: "Switches"
        }
    }
}

struct DesktopAnswerNext: View {
    let request: String
    let review: () -> Void

    var body: some View {
        HStack {
            Label("Next, review “\(request)”", systemImage: "arrow.turn.down.right")
                .foregroundStyle(palette.textSecondary.color)
            Spacer()
            Button("Continue", action: review)
                .buttonStyle(.kit())
                .accessibilityIdentifier("desktopAsk.continueAnswer")
        }
        Divider()
    }
}

struct DesktopChoiceActions: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    @Binding var work: Task<Void, Never>?

    var body: some View {
        if !mac.ask.services.link.isPending {
            HStack {
                if desktop.canBrowseControls {
                    Button("Other Controls…", systemImage: "magnifyingglass") {
                        work = Task { await desktop.browseControls(on: mac) }
                    }
                    .buttonStyle(.kit())
                    .accessibilityIdentifier("desktopAsk.otherControls")
                }
                Button("Edit Request") { desktop.revise(on: mac) }
                    .buttonStyle(.kit())
                    .accessibilityIdentifier("desktopAsk.editChoice")
            }
        }
    }
}

struct DesktopControlChoices: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let controls: [ScreenControl]
    let method: AskMethod
    @Binding var work: Task<Void, Never>?
    @State private var filter = ""

    var body: some View {
        if DesktopPlan.asksForField(desktop.words) {
            Text("Choose a text field. Check the draft before you approve it.")
                .foregroundStyle(palette.textSecondary.color)
        }
        if desktop.request?.visualSearch == true {
            Label("Controls in this row", systemImage: "rectangle.split.3x1").font(.headline)
            if let label = desktop.request?.label {
                Text(verbatim: label.value.text).font(.callout).foregroundStyle(palette.textSecondary.color)
            }
            Text("Choose a control to see its location and review the next step.")
                .foregroundStyle(palette.textSecondary.color)
        } else if let moved = desktop.request?.movedControl, controls == [moved] {
            Label("\(moved.name) moved", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                .font(.headline)
            Text("Check the new location. Select the control to review it again.")
                .foregroundStyle(palette.textSecondary.color)
        } else if desktop.words == desktop.talk.conversation.turns.last?.said {
            Text("Which one do you mean?").font(.headline)
        } else if !desktop.words.isEmpty {
            Text(verbatim: desktop.words).font(.headline)
        }
        if let request = desktop.request, request.browsingControls {
            let matches = DesktopAsk.matchingControls(controls, filter: filter)
            let fields = !AskFinder.canNameButton(request.words)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.textSecondary.color)
                TextField(fields ? "Filter text fields" : "Filter controls by name", text: $filter)
                    .textFieldStyle(.plain)
                    .accessibilityIdentifier("desktopAsk.filterControls")
                if !filter.isEmpty {
                    Button("Clear Filter", systemImage: "xmark.circle.fill") { filter = "" }
                        .buttonStyle(.plain).labelStyle(.iconOnly)
                }
                Text("\(matches.count) of \(controls.count)").font(.caption.monospacedDigit())
                    .foregroundStyle(palette.textSecondary.color)
            }
            .padding(9)
            .background(palette.badge.color.opacity(0.6), in: .rect(cornerRadius: KitRadius.inner))
            if request.look?.reading.isComplete == false {
                Text("Vetro could only read part of this window.").foregroundStyle(palette.textSecondary.color)
            }
            if matches.isEmpty {
                Text("No matches. Try part of the name or clear the filter.")
                    .foregroundStyle(palette.textSecondary.color)
            }
            DesktopControlRows(mac: mac, desktop: desktop, shown: matches)
        } else {
            DesktopControlRows(mac: mac, desktop: desktop, shown: controls)
        }
        if method == .model || desktop.request?.browsingControls == true {
            DesktopChoiceActions(mac: mac, desktop: desktop, work: $work)
        }
    }
}

extension DesktopAskView {
    @ViewBuilder func source(_ method: AskMethod) -> some View {
        if method == .model {
            Text("AI suggestion. Check the highlighted control.").foregroundStyle(palette.textSecondary.color)
        }
    }
}

struct DesktopControlRows: View {
    let mac: HostSessionController
    let desktop: DesktopAsk
    let shown: [ScreenControl]
    @FocusState private var focusedControl: Int?

    var body: some View {
        let focus = $focusedControl
        let spoken = desktop.commands.isRecording && shown == desktop.spokenChoices
            ? DesktopVoiceCommands(mac.ask.services.preferences.locale).choices : []
        LazyVStack(spacing: 6) {
            ForEach(shown) { control in
                Button {
                    desktop.check(DesktopHand())
                    desktop.choose(control, on: mac)
                    Task { await desktop.proceed(on: mac) }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: control.symbol).foregroundStyle(palette.textAction.color).frame(width: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: control.name).font(.body.weight(.medium))
                            Text(verbatim: desktop.details(control)).font(.caption)
                                .foregroundStyle(palette.textSecondary.color)
                        }
                        Spacer()
                        if let index = shown.firstIndex(of: control), spoken.indices.contains(index) {
                            HStack(spacing: 5) {
                                Image(systemName: "waveform").foregroundStyle(palette.textAction.color)
                                    .accessibilityHidden(true)
                                Text(verbatim: spoken[index]).font(.callout.weight(.semibold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(palette.textAction.color.opacity(0.1), in: Capsule())
                        }
                        if let place = desktop.place(of: control) { ControlPlaceMap(place: place) }
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .padding(10)
                    .background(palette.badge.color.opacity(0.55), in: .rect(cornerRadius: KitRadius.inner))
                }
                .buttonStyle(.plain)
                .focused(focus, equals: control.id)
                .onHover { over in
                    mac.ask.services.panel.mark(over ? desktop.frame(of: control) : nil)
                }
            }
        }
        .onChange(of: shown) {
            focusedControl = nil
            mac.ask.services.panel.mark(nil)
        }
        .onChange(of: focusedControl) { _, id in
            guard case .choose = desktop.phase else { return }
            mac.ask.services.panel.mark(shown.first { $0.id == id }.flatMap(desktop.frame))
        }
    }
}

extension DesktopAsk {
    func details(_ control: ScreenControl) -> String {
        let role = switch control.kind {
        case .button: "Button"
        case .tab: "Tab"
        case .link: "Link"
        case .menu: "Menu"
        case .field: "Text field"
        case .onOffSwitch: control.isOn.map { $0 ? "Switch on" : "Switch off" } ?? "Switch"
        }
        return place(of: control).map { role + " · " + $0.label } ?? role
    }
}
