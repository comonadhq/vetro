import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct DesktopRequestView: View {
    let mac: HostSessionController
    @Bindable var desktop: DesktopAsk
    let hasTarget: Bool

    var body: some View {
        if desktop.draft.isRecording {
            DesktopRecording(desktop: desktop, language: mac.ask.services.preferences.locale.identifier(.bcp47))
        } else {
            request
        }
    }

    private var request: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Request type", selection: $desktop.mode) {
                if !mac.ask.services.assistant.showOnly {
                    Text("Review & Act").tag(DesktopAsk.Mode.review)
                    if mac.ask.services.assistant.provider.canPlanAndExplain {
                        Text("Plan").tag(DesktopAsk.Mode.plan)
                    }
                }
                Text("Show Me").tag(DesktopAsk.Mode.show)
                Text("Explore").tag(DesktopAsk.Mode.explore)
                Text("Read").tag(DesktopAsk.Mode.read)
                Text("Menus").tag(DesktopAsk.Mode.menus)
            }
            .pickerStyle(.segmented).labelsHidden()
            if desktop.draft.problem != nil {
                DesktopVoice(mac: mac, desktop: desktop, canListen: hasTarget)
            }
            plan
            if case let .blocked(block) = desktop.target(on: mac), desktop.talk.notice == nil {
                Text(verbatim: block.text).foregroundStyle(palette.textSecondary.color)
            }
            if desktop.words.isEmpty, desktop.mode == .review {
                practice
                examples
            } else if !desktop.words.isEmpty {
                Button("Clear") { desktop.reset() }.buttonStyle(.kit())
            }
        }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "scope").font(.title2).foregroundStyle(palette.textAction.color)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Try it in this window").font(.headline)
                    Text("Choose a control to see where it is. Nothing will be pressed.")
                        .font(.callout).foregroundStyle(palette.textSecondary.color)
                }
                Spacer()
                Button("Try Explore") {
                    desktop.mode = .explore
                    Task { await desktop.find(on: mac) }
                }.buttonStyle(.kit(.prominent)).disabled(!hasTarget)
            }
        }
        .padding(14).background(palette.textAction.color.opacity(0.08), in: .rect(cornerRadius: KitRadius.outer))
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 10) {
            example("folder", "Move travel receipts into a folder called Expenses")
            example("macwindow.on.rectangle", DesktopPlan.chooseWindow)
            example("macwindow", "Put this window on the left half")
            example("rectangle.split.2x1", "Open Notes and Calendar side by side")
            example("square.grid.2x2", "Open Calculator")
            example("note.text", "Open Notes and create a note saying Book train tickets")
            example("envelope", "Open Mail and draft an email to Sam with subject Travel saying See you at 9")
            example("magnifyingglass", "Where is Search?")
            example("switch.2", "Which switches are on?")
            example("text.viewfinder", "Read this window")
            example("eyedropper", "Show colors and shapes")
            if mac.ask.services.assistant.vision.available {
                example("viewfinder", "Find the bicycle in this picture")
                example("photo", "Describe this image")
            }
            if mac.ask.services.assistant.provider.canPlanAndExplain {
                example("sparkles", "Summarize this window")
            }
            example("calendar.badge.clock", "Which task is due first?")
            example("tablecells", "Who owns Book studio?")
            example("text.cursor", "Fill the Location field with Room 4")
            example("arrow.down", "Scroll down")
            example("globe", "Visit example.org in Safari")
            example("folder", "Rename folder Estimates to Quotes")
            example("doc.text.magnifyingglass", "Find “travel” in the document and show me the next match")
        }
    }

    private func example(_ symbol: String, _ title: String) -> some View {
        Button {
            desktop.words = title
            mac.ask.services.panel.bar.options = false
            mac.ask.services.panel.expand()
        } label: {
            Label(title, systemImage: symbol)
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(palette.badge.color.opacity(0.55), in: .rect(cornerRadius: KitRadius.inner))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var plan: some View {
        if desktop.mode == .plan {
            Label("Plan a task on this Mac", systemImage: "list.number").font(.headline)
            if let stages = GoalSeries.parse(desktop.words), stages.count > 1 {
                DesktopGoalsList(stages: stages[...])
                Text("Vetro plans each goal in its own window. Review each app switch first.")
                    .font(.callout).foregroundStyle(palette.textSecondary.color)
            } else if desktop.words.isEmpty {
                Text("Use this window or name another app. Review the switch before Vetro reads the new window.")
                    .foregroundStyle(palette.textSecondary.color)
                example("rectangle.lefthalf.inset.filled", "Put this window on the left and show a preview")
                example("text.viewfinder", "Center this window and read the visible text")
                example("photo.on.rectangle", "Open Photos then fit the image to the window")
                example("square.stack", "Center this window then switch to Calendar and show next month")
            } else if !desktop.canStart {
                Text("Use a short goal for navigation or reading. Use Review & Act to enter text.")
                    .foregroundStyle(palette.textSecondary.color)
            } else {
                Text("Review the plan before you choose the first step.").foregroundStyle(palette.textSecondary.color)
            }
        } else if desktop.mode == .read {
            Text("Read visible rows once. Search, compare dates or add amounts on this Mac.")
                .foregroundStyle(palette.textSecondary.color)
            if desktop.words.isEmpty {
                HStack {
                    Button("Read this window") { desktop.words = "Read this window" }
                    Button("Colors & Shapes") { desktop.words = "Show colors and shapes" }
                    Button("Total amounts") { desktop.words = "Total visible amounts" }
                    Button("Due first") { desktop.words = "Which task is due first?" }
                }.buttonStyle(.kit())
            }
        } else if desktop.mode == .explore {
            if !desktop.canStart {
                Text("Use a shorter question.").foregroundStyle(palette.textDestructive.color)
            } else {
                Text("Browse without changing anything. Ask where a control is or how many there are.")
                    .foregroundStyle(palette.textSecondary.color)
                if desktop.words.isEmpty {
                    HStack {
                        Button("How many buttons?") { desktop.words = "How many buttons?" }
                        Button("Which switches are on?") { desktop.words = "Which switches are on?" }
                    }
                    .buttonStyle(.kit())
                }
            }
        } else if desktop.mode == .menus {
            if !desktop.words.isEmpty, desktop.menuQuery == nil {
                Text("Use a shorter menu name on one line.").foregroundStyle(palette.textDestructive.color)
            } else {
                Text("See the menu path and keyboard shortcut before choosing a command.")
                    .foregroundStyle(palette.textSecondary.color)
            }
        } else if desktop.words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text(
                desktop.mode == .show ? "Highlight one control without using it."
                    : "Separate steps with “then”. You review each action before it runs."
            )
            .foregroundStyle(palette.textSecondary.color)
        } else {
            switch desktop.preview {
            case let .failure(problem):
                Text(problem.message).foregroundStyle(palette.textDestructive.color)
            case let .success(plan) where desktop.mode == .show && !desktop.isGuideDraft && plan.steps.count > 1:
                Text("Ask for one control at a time in Show Me.").foregroundStyle(palette.textDestructive.color)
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
