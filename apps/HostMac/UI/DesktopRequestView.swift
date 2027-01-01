import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct DesktopRequestView: View {
    let mac: HostSessionController
    @Bindable var desktop: DesktopAsk

    private var promise: String { mac.ask.services.preferences.approval.promise }

    var body: some View {
        if desktop.draft.isRecording {
            DesktopRecording(desktop: desktop, language: mac.ask.services.preferences.locale.identifier(.bcp47))
        } else {
            request
        }
    }

    private var request: some View {
        VStack(alignment: .leading, spacing: 12) {
            draft
            if case let .blocked(block) = desktop.target(on: mac), desktop.talk.notice == nil {
                Text(verbatim: block.text).foregroundStyle(palette.textSecondary.color)
            }
            if desktop.words.isEmpty {
                examples
            } else {
                Button("Clear") { desktop.reset() }.buttonStyle(.kit())
            }
        }
        .onChange(of: desktop.words.isEmpty) { _, isEmpty in
            if isEmpty, desktop.phase == .idle { desktop.mode = .review }
        }
    }

    private var examples: some View {
        let examples = DesktopExamples(
            front: mac.frontmostAppObserver.frontApp()?.app.bundleID.value,
            skills: mac.ask.services.skills.book.skills,
            onlyPoints: mac.ask.services.assistant.showOnly
        )
        return VStack(alignment: .leading, spacing: 10) {
            if !examples.doing.isEmpty { group("Do", examples.doing) }
            group("Find", examples.finding)
        }
    }

    @ViewBuilder private func group(_ title: String, _ examples: [DesktopExamples.Example]) -> some View {
        Text(verbatim: title)
            .font(.callout.weight(.semibold)).foregroundStyle(palette.textSecondary.color)
            .accessibilityAddTraits(.isHeader)
        ForEach(examples) { example in
            Button {
                desktop.replaceWords(example.words)
                mac.ask.services.panel.bar.options = false
                mac.ask.services.panel.expand()
            } label: {
                Label(example.words, systemImage: example.symbol)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(palette.badge.color.opacity(0.55), in: .rect(cornerRadius: KitRadius.inner))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var draft: some View {
        if desktop.words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(
                verbatim: mac.ask.services.assistant.showOnly
                    ? "Name a control or ask a question. Vetro shows the place, and you click." :
                    "Say “then” between steps. " + promise
            )
            .foregroundStyle(palette.textSecondary.color)
        } else if desktop.mode == .plan {
            goals
        } else {
            switch desktop.preview {
            case let .failure(problem):
                Text(problem.message).foregroundStyle(palette.textDestructive.color)
            case let .success(plan):
                ForEach(plan.steps.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        KitStepIndex(place: KitStepPlace(number: index + 1, count: plan.steps.count), state: .next)
                        Text(verbatim: plan.steps[index].value).foregroundStyle(palette.textSecondary.color)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    @ViewBuilder private var goals: some View {
        Label("Plan for This Mac", systemImage: "list.number").font(.headline)
        if let stages = GoalSeries.parse(desktop.words), stages.count > 1 {
            DesktopGoalsList(stages: stages[...])
            Text("Vetro plans each goal in its own window. Review each app switch first.")
                .font(.callout).foregroundStyle(palette.textSecondary.color)
        } else {
            Text(
                desktop.canStart ? "Review the plan before you choose the first step."
                    : "Use a short goal. To enter text, ask for that one step."
            )
            .foregroundStyle(palette.textSecondary.color)
        }
    }
}

struct DesktopAlternativeButtons: View {
    let options: [DesktopAsk.Alternative]
    let take: (DesktopAsk.Alternative) -> Void

    var body: some View {
        if !options.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Or try").font(.callout).foregroundStyle(palette.textSecondary.color)
                HStack {
                    ForEach(options) { option in
                        Button(option.title) { take(option) }.buttonStyle(.kit())
                    }
                }
            }
        }
    }
}

struct DesktopGoalsList: View {
    let stages: ArraySlice<AskText>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(stages.indices, id: \.self) { index in
                let text = stages[index].value
                let destination = DestinationGoal(text)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    KitStepIndex(place: KitStepPlace(number: index + 1, count: stages.endIndex), state: .next)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: destination?.command ?? "This window").font(.body.weight(.medium))
                        Text(verbatim: destination?.goal ?? text).font(.callout)
                            .foregroundStyle(palette.textSecondary.color)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(palette.badge.color.opacity(0.45), in: .rect(cornerRadius: KitRadius.outer))
    }
}

struct DesktopReplacementView: View {
    let mac: HostSessionController
    @Bindable var desktop: DesktopAsk
    @Binding var work: Task<Void, Never>?
    @FocusState private var editing: Bool

    var body: some View {
        let text = desktop.replacement ?? ""
        let preview = Result(catching: { () throws(AskPlan.Problem) in try DesktopPlan.make(text) })
        VStack(alignment: .leading, spacing: 10) {
            TextField("Type another request…", text: Binding(
                get: { desktop.replacement ?? "" },
                set: { if desktop.replacement != nil { desktop.replacement = $0 } }
            ))
            .font(.body)
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .focused($editing)
            .onAppear { editing = true }
            .onChange(of: mac.ask.services.panel.bar.focus) { editing = true }
            .onSubmit { replace() }
            .accessibilityIdentifier("desktopAsk.replacement")
            if case let .failure(problem) = preview, !text.isEmpty {
                Text(problem.message).foregroundStyle(palette.textDestructive.color)
            } else {
                Text("Resume keeps the paused request. Review Instead replaces its remaining steps.")
                    .font(.callout).foregroundStyle(palette.textSecondary.color)
            }
            HStack {
                Button("Resume") {
                    desktop.check(DesktopHand())
                    work = Task { await desktop.resume(on: mac) }
                }
                .buttonStyle(.kit())
                .accessibilityIdentifier("desktopAsk.resume")
                Spacer()
                Button("Review Instead", action: replace)
                    .buttonStyle(.kit(.prominent))
                    .disabled((try? preview.get()) == nil)
                    .accessibilityIdentifier("desktopAsk.replace")
            }
        }
    }

    private func replace() {
        let hand = DesktopHand()
        work = Task { await desktop.startReplacement(on: mac, trusted: hand.source != .program) }
    }
}
