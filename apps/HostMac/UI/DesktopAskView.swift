import AppKit
import AskEngine
import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct DesktopAskView: View {
    let mac: HostSessionController
    @Bindable var desktop: DesktopAsk
    @State private var hoveringApproval = false
    @State private var markOpen: CGFloat = 1
    @State private var work: Task<Void, Never>?
    @FocusState private var editing: Bool
    @State private var kind: AskTargetKind?
    @State private var frontName: String?
    @State private var frontIcon: CGImage?
    @State private var frontPID: Int32?
    @State private var bodyHeight: CGFloat = 406
    @State private var headerHeight: CGFloat = 58
    @State private var footerHeight: CGFloat = 0
    private var height: CGFloat { ceil(headerHeight + bodyHeight + (isOffer ? footerHeight : 0)) + 76 }

    @Environment(\.vetroOptics) private var optics
    private var reduceMotion: Bool { optics.motion != .full }

    private var panel: DesktopAskWindow { mac.ask.services.panel }
    private var bar: DesktopBar { panel.bar }

    private var layout: DesktopBar.Layout {
        if bar.folded { return .folded }
        guard mac.ask.isOn, mac.activeSessionID == nil, desktop.phase == .idle,
              !bar.options, !desktop.draft.isRecording, !desktop.talk.isOn,
              !desktop.talk.recorder.isActive, desktop.talk.notice == nil,
              desktop.mode == .review else { return .card }
        if desktop.words.isEmpty { return .entry }
        if case let .success(plan) = desktop.preview, plan.steps.count == 1 { return .entry }
        return .card
    }

    var body: some View {
        VStack(spacing: 10) {
            if bar.folded {
                Button { panel.expand() } label: { DesktopMark(side: 48, open: markOpen) }
                    .buttonStyle(.plain)
                    .help("Ask Vetro")
                    .accessibilityLabel("Open Ask Vetro")
                    .accessibilityIdentifier("desktopAsk.expand")
            } else {
                if layout == .card {
                    card.transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
                DesktopCommandBar(
                    mac: mac,
                    desktop: desktop,
                    editing: $editing,
                    target: frontName,
                    icon: frontIcon,
                    hoveringApproval: hoveringApproval,
                    markOpen: markOpen
                ) {
                    startRequest()
                }
            }
        }
        .onChange(of: bar.folded, initial: true) { markOpen = bar.folded ? 0 : 1 }
        .tint(KitTint.blue.color)
        .padding(2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(KitMotion.quick.animation(reduceMotion: reduceMotion), value: layout)
        .onChange(of: layout, initial: true) { _, next in
            panel.resize(next, height: height, animated: !reduceMotion)
        }
        .onChange(of: height) {
            if layout == .card { panel.resize(layout, height: height, animated: !reduceMotion) }
        }
        .onChange(of: bar.focus) { if !desktop.isBusy { editing = true } }
        .onExitCommand { escape() }
        .sheet(item: Bindable(bar).page) { page in
            switch page {
            case .microphone: AskMicrophoneSheet(mac: mac, options: mac.ask.services.preferences)
            case .skippedApps: AskSkippedAppsSheet(mac: mac, options: mac.ask.services.preferences)
            }
        }
        .modifier(DesktopVoiceSafetyModifier(mac: mac, desktop: desktop, panel: panel))
        .onChange(of: desktop.phase, initial: true) { _, phase in
            hoveringApproval = false
            panel.observeTakeover(desktop.takeoverHandler(on: mac))
            editing = phase == .idle && !bar.folded
            if phase != .idle { bar.options = false }
            if desktop.overview == nil { kind = nil }
            if case let .label(_, frame) = phase {
                panel.mark(frame)
            } else {
                panel.mark(phase.highlightedControl.flatMap(desktop.frame))
            }
        }
        .task {
            while !Task.isCancelled {
                if !bar.folded, !desktop.isBusy { refreshTarget() }
                try? await Task.sleep(for: .milliseconds(400))
            }
        }
        .task(id: idleAction) {
            guard let idleAction, await (try? Task.sleep(for: .seconds(30))) != nil,
                  self.idleAction == idleAction else { return }
            if idleAction.option == .fold { panel.fold() } else { panel.close() }
        }
        .onChange(of: desktop.mode) {
            desktop.draft.cancel()
        }
        .onChange(of: mac.ask.services.assistant.showOnly, initial: true) {
            if mac.ask.services.assistant.showOnly { desktop.mode = .show }
        }
        .onChange(of: mac.ask.services.assistant.provider) {
            if desktop.mode == .plan {
                desktop.cancel()
                desktop.mode = .review
            }
        }
        .onDisappear {
            panel.observeTakeover(nil)
            panel.observeEscape(nil)
            mac.ask.services.shortcut.awaitApproval(false, on: mac)
            mac.ask.services.shortcut.awaitUndo(false, on: mac)
            work?.cancel()
        }
    }

    private struct IdleAction: Equatable {
        let option: DesktopPreferences.IdleBar
        let focus: Int
    }

    private var idleAction: IdleAction? {
        let options = mac.ask.services.preferences
        guard options.idleBar != .open, layout == .entry, !bar.folded, desktop.words.isEmpty,
              !bar.isInUse, !mac.ask.services.link.connected else { return nil }
        return IdleAction(option: options.idleBar, focus: bar.focus)
    }

    private func startRequest() {
        guard desktop.canStart, !desktop.isBusy else { return }
        if case let .blocked(block) = desktop.target(on: mac) {
            desktop.talk.notice = .blocked(block)
            return
        }
        editing = false
        let hand = DesktopHand()
        work = Task { desktop.clearSpokenOrigin()
            await desktop.find(on: mac, trusted: hand.source != .program)
        }
    }

    private var showsRequest: Bool {
        guard !desktop.talk.isOn, !desktop.talk.recorder.isActive else { return false }
        return desktop.talk.notice == nil || desktop.draft.isRecording || bar.options || desktop.mode != .review
    }

    func go(_ step: @escaping @MainActor () async -> Void) {
        desktop.check(DesktopHand())
        work = Task { await step() }
    }

    private func escape() {
        if desktop.draft.isRecording {
            desktop.draft.cancel()
        } else if desktop.talk.recorder.isActive {
            desktop.talk.recorder.cancel()
        } else if desktop.talk.isOn {
            work?.cancel()
            desktop.stopTalking()
        } else if desktop.isBusy || !desktop.remaining.isEmpty {
            if desktop.filing?.stopAfterCurrentFile() == true { return }
            work?.cancel()
            desktop.cancel()
        } else if bar.options {
            bar.options = false
        } else {
            panel.fold()
        }
    }

    private var isOffer: Bool { !mac.ask.isOn && mac.activeSessionID == nil }

    private var card: some View {
        VStack(spacing: 0) {
            Group {
                if isOffer {
                    Color.clear.frame(height: 1)
                } else {
                    DesktopAskHeader(
                        mac: mac,
                        desktop: desktop,
                        frontName: frontName,
                        frontIcon: frontIcon,
                        stop: escape
                    )
                    .padding(.horizontal, 18).padding(.vertical, 10)
                }
            }
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { headerHeight = $0 }
            if !isOffer { Divider() }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if mac.activeSessionID != nil {
                        Text("Use Ask in Commands on the connected device, or end the session to ask on this Mac.")
                    } else if isOffer {
                        DesktopTurnOnCard(mac: mac)
                    } else {
                        content
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { bodyHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            if isOffer {
                Divider()
                DesktopTurnOnButtons(mac: mac)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { footerHeight = $0 }
            }
        }
        .frame(maxHeight: max(100, height - 74))
        .background(palette.card.color, in: .rect(cornerRadius: KitRadius.panel))
        .overlay(RoundedRectangle(cornerRadius: KitRadius.panel).strokeBorder(.primary.opacity(0.09)))
        .clipShape(.rect(cornerRadius: KitRadius.panel))
    }
}

private extension DesktopAskView {
    @ViewBuilder var content: some View {
        if desktop.talk.recorder.isActive { DesktopSkillRecorderView(mac: mac, desktop: desktop) }
        if desktop.talk.hasNews {
            DesktopTalkView(mac: mac, desktop: desktop)
        }
        if desktop.isBusy, let series = desktop.goals {
            Label("Goal \(series.index + 1) of \(series.goals.count)", systemImage: "square.stack")
                .font(.callout.weight(.semibold)).foregroundStyle(palette.textAction.color)
        }
        if desktop.isBusy, desktop.total > 1, desktop.filing == nil {
            let steps = desktop.total - (desktop.goals?.later.count ?? 0)
            if steps > 1 { DesktopPlanProgress(number: desktop.number, total: steps) }
            if desktop.canContinueAnswer || desktop.canContinueGuideStep, let next = desktop.remaining.first {
                DesktopAnswerNext(request: next.value) { go { await desktop.next(on: mac) } }
            }
        }
        if mac.ask.services.link.isPending {
            Label(mac.ask.services.link.reviewNotice, systemImage: "link")
                .font(.callout.weight(.medium)).foregroundStyle(palette.textSecondary.color)
        }
        if desktop.commands.isRecording, desktop.missedCommand {
            Label("Command unclear. Say a phrase shown here or use the buttons.", systemImage: "waveform.badge.minus")
                .font(.callout.weight(.medium)).foregroundStyle(palette.textSecondary.color)
                .accessibilityIdentifier("desktopAsk.missedVoiceCommand")
        }
        switch desktop.phase {
        case .idle:
            if showsRequest {
                DesktopRequestView(mac: mac, desktop: desktop, hasTarget: frontPID != nil)
            }
        case let .tool(preview):
            DesktopToolReview(mac: mac, preview: preview)
        case let .share(controls):
            DesktopShareView(mac: mac, controls: controls)
        case let .rowConsent(command, label):
            DesktopStepCard(symbol: "rectangle.split.3x1", title: command, detail: "Beside “\(label)”")
            Text("Read visible labels once to identify the row? Vetro skips editable fields.")
            Button("Find Row") {
                desktop.check(DesktopHand())
                work = Task {
                    await desktop.resolveRow(on: mac)
                    await desktop.proceed(on: mac)
                }
            }
            .buttonStyle(.kit(.consent))
        case .reading, .readConsent, .scroll, .site, .suggestion:
            DesktopInspectionView(mac: mac, desktop: desktop, work: $work)
        case .window, .restoredWindow, .windows, .focus, .bringForward:
            DesktopWindowReview(mac: mac, desktop: desktop, work: $work)
        case .files:
            if let job = desktop.filing { DesktopFilingView(mac: mac, job: job, work: $work) }
        case let .paused(_, takeover):
            DesktopStepCard(
                symbol: "pause.fill",
                title: takeover ? "Paused while you use the Mac" : "Paused",
                detail: desktop.words
            )
            if desktop.replacement != nil {
                DesktopReplacementView(mac: mac, desktop: desktop, work: $work)
            } else {
                Text(
                    "Vetro looks at the window again when you resume. \(mac.ask.services.preferences.approval.promise)"
                )
                .foregroundStyle(palette.textSecondary.color)
                HStack {
                    Button("Resume") { go { await desktop.resume(on: mac) } }
                        .buttonStyle(.kit(.prominent))
                        .accessibilityIdentifier("desktopAsk.resume")
                    manualCompletion
                    if desktop.canReplace {
                        Button("New Request…") { desktop.beginReplacement(on: mac) }.buttonStyle(.kit())
                    }
                }
            }
        case .looking, .acting:
            DesktopSaidLine(desktop: desktop)
            if !desktop.isListening { ProgressView().controlSize(.small) }
            AskQuestionNotice(mac: mac)
        case let .menus(matches):
            let guided = mac.ask.services.preferences.guideOnly(matches.app.bundleID.value)
            DesktopMenuResults(matches: matches, readOnly: guided || mac.ask.services.assistant.showOnly) { row in
                desktop.check(DesktopHand())
                work = Task {
                    await desktop.reviewMenu(row, on: mac)
                    await desktop.proceed(on: mac)
                }
            }
        case let .menuReview(row):
            DesktopReviewCard(
                mac: mac,
                desktop: desktop,
                step: .init(
                    symbol: "menubar.rectangle",
                    title: "Choose \(row.command.title)",
                    detail: row.command.menuPath
                ),
                work: $work,
                hovering: $hoveringApproval,
                action: desktop.approveMenu
            ) {}
        case let .choose(controls, method):
            source(method)
            DesktopSaidLine(desktop: desktop)
            if let overview = desktop.overview {
                let answer = WindowAnswer(desktop.words, controls: controls, kind: kind, partial: overview.isPartial) {
                    desktop.place(of: $0)?.description
                }
                DesktopOverviewView(
                    overview: overview,
                    answer: answer,
                    kind: $kind,
                    question: $desktop.words,
                    readingAnswer: desktop.readingAnswer,
                    toggleSpeech: {
                        if desktop.readingAnswer {
                            desktop.stopSpeaking()
                        } else {
                            desktop.readAnswer(answer, on: mac, using: mac.ask.services.preferences.synthesizer())
                        }
                    },
                    refresh: {
                        kind = nil
                        work = Task { await desktop.refreshControls(on: mac) }
                    }
                )
                .onChange(of: kind) { desktop.stopSpeaking() }
                DesktopControlRows(mac: mac, desktop: desktop, shown: answer.evidence)
            } else {
                DesktopControlChoices(
                    mac: mac,
                    desktop: desktop,
                    controls: controls,
                    method: method,
                    work: $work
                )
            }
        case let .text(control, method):
            source(method)
            DesktopStepCard(symbol: control.symbol, title: control.name, detail: desktop.details(control))
            Text("Add text at the end of this field.")
            TextField("Text to add", text: $desktop.typed, axis: .vertical)
            Button(desktop.runsUnasked(on: mac) ? "Continue" : "Review") {
                desktop.check(DesktopHand())
                desktop.reviewText(on: mac)
                work = Task { await desktop.proceed(on: mac) }
            }
            .disabled(desktop.typed.isEmpty || desktop.typed.utf8.count > AskWireLimits.maxTypedBytes)
        case let .review(control, action, method):
            source(method)
            DesktopControlReview(
                mac: mac, desktop: desktop, control: control, action: action, work: $work, hovering: $hoveringApproval
            )
        case let .show(control, method):
            source(method)
            DesktopStepCard(symbol: control.symbol, title: control.name, detail: desktop.details(control))
            DesktopGuidance(mac: mac, desktop: desktop)
            if method == .model { DesktopChoiceActions(mac: mac, desktop: desktop, work: $work) }
            if desktop.canInspectLink(control, on: mac) {
                Button("Review Link…") { work = Task { await desktop.inspectLink(control, on: mac) } }
                    .buttonStyle(.kit(.prominent))
            }
            if desktop.canOfferPress(control, on: mac) {
                Button("Review Press…") { desktop.offerPress(control, on: mac) }.buttonStyle(.kit())
            }
            HStack {
                manualCompletion
                if desktop.overview != nil {
                    Button("All Controls") { desktop.returnToControls(on: mac) }.buttonStyle(.kit())
                }
                if !desktop.canContinueAnswer, !desktop.canContinueGuideStep {
                    Button("Done") { desktop.reset() }.buttonStyle(.kit(.prominent))
                }
            }
        case let .label(name, _):
            DesktopStepCard(symbol: "text.viewfinder", title: name, detail: "Read from the button image")
            Text("Check the highlighted button in the app. Vetro won’t press it.")
            HStack {
                manualCompletion
                Button("Done") { desktop.reset() }.buttonStyle(.kit(.prominent))
            }
        case let .ended(end):
            let noPlan = desktop.currentMode == .plan && end == .unclear
            if desktop.talk.notice == nil {
                Text(
                    noPlan ? "No clear plan. Try a smaller goal or choose Review & Act."
                        : desktop.feedback?.message ?? end.desktopMessage
                )
                .font(.callout)
                .accessibilityIdentifier("desktopAsk.outcome")
            }
            if desktop.canEdit {
                Text(verbatim: desktop.words).font(.body.weight(.medium))
                if desktop.pageOffer != nil {
                    HStack(spacing: 12) {
                        Image(systemName: "safari").font(.title2).foregroundStyle(palette.textAction.color)
                        Text("Let Vetro read this page’s controls once using Accessibility.")
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Find Page Controls") {
                            work = Task { await desktop.findPageControls(on: mac) }
                        }
                        .buttonStyle(.kit(.consent))
                        .accessibilityIdentifier("desktopAsk.findPage")
                    }
                    .padding(12)
                    .background(palette.textAction.color.opacity(0.08), in: .rect(cornerRadius: KitRadius.outer))
                }
                if let title = desktop.revealTitle {
                    Button("Review “\(title)”…") { go { await desktop.lookFurther(on: mac, expand: true) } }
                        .buttonStyle(.kit())
                }
                HStack {
                    Button("Edit Request") { desktop.edit(on: mac) }
                        .buttonStyle(.kit(desktop.pageOffer == nil ? .prominent : .standard))
                    if desktop.canFindInWindow {
                        Button("Find in Window…") { work = Task { await desktop.findInWindow(on: mac) } }
                            .buttonStyle(.kit())
                    }
                    if desktop.canLookFurther {
                        Button("Scroll & Look Again") { go { await desktop.lookFurther(on: mac) } }
                            .buttonStyle(.kit())
                    }
                    Button("Clear") { desktop.reset() }.buttonStyle(.kit())
                }
            } else if let next = desktop.remaining.first {
                DesktopStepCard(symbol: "arrow.right", title: desktop.title(of: next), detail: "Next step")
                Button("Continue") { go { await desktop.next(on: mac) } }
                    .buttonStyle(.kit(.prominent))
            } else {
                Button("New Request") { desktop.reset() }.buttonStyle(.kit(.prominent))
            }
        }
    }
}

private extension DesktopAskView {
    @ViewBuilder var manualCompletion: some View {
        if desktop.canCompleteManually {
            Button("I Did This Step") { desktop.completedManually(on: mac) }.buttonStyle(.kit())
        }
    }

    func refreshTarget() {
        guard let app = desktop.refreshDraft(on: mac) else {
            (frontName, frontIcon, frontPID) = (nil, nil, nil)
            return
        }
        guard frontPID != app.processID || frontName != app.app.name else { return }
        frontPID = app.processID
        frontName = app.app.name
        frontIcon = WindowAppIcon.source(processID: app.processID, bundleID: app.app.bundleID.value)
    }
}
