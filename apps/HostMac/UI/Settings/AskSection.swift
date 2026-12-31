import AVFoundation
import SwiftUI

private let palette = KitPalette.standard

struct AskSection: View {
    let controller: HostSessionController
    @State private var isAsking = false

    private var assistant: AskAssistant { controller.ask.services.assistant }

    private var line: String {
        controller.ask.isOn ? assistant.availability : "Off. This Mac reads no screen for Ask."
    }

    var body: some View {
        KitSectionHeader(title: "Ask")
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "sparkle.magnifyingglass", tint: .purple),
                title: "Find a Step on the Screen",
                subtitle: line
            ) {
                if controller.ask.isOn {
                    Button("Turn Off") { controller.turnAsk(false) }
                        .buttonStyle(.kit())
                } else {
                    Button("Turn On...") { isAsking = true }
                        .buttonStyle(.kit(.prominent))
                }
            }
            if controller.ask.isOn {
                KitRow(title: "Set Up Ask on This Mac", subtitle: "Check access, choose a model and try a request.") {
                    Button("Show Guide") { isAsking = true }.buttonStyle(.kit())
                }
                modelPicker
                if assistant.provider == .downloaded { confidence }
                shortcutPicker
                if controller.ask.services.shortcut.selection != .off { typingShortcut }
                showOnlyToggle
                DesktopApprovalRow(mac: controller, options: controller.ask.services.preferences)
                DesktopPreferenceRows(mac: controller, options: controller.ask.services.preferences)
                KitRow(
                    title: "Read Button Labels in the Picture",
                    subtitle: "Reads the picture of unnamed buttons on this Mac. Vetro only points."
                ) {
                    Toggle("Read Button Labels", isOn: Binding(
                        get: { assistant.readsButtons },
                        set: { controller.readAskButtonLabels($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                if controller.ask.task != nil {
                    KitRow(title: "Current Request") {
                        Button("Stop") { controller.interruptAsk(.stopped) }
                            .buttonStyle(.kit())
                    }
                }
            }
            if controller.ask.isOn || assistant.hasFile || assistant.savedBytes > 0 || assistant.progress != nil {
                download
                if controller.ask.isOn, assistant.hasDownload, assistant.progress == nil {
                    DesktopModelRows(assistant: assistant)
                }
            }
            DesktopVisionRow(mac: controller)
            let voice = controller.ask.services.preferences.speech
            if controller.ask.isOn || voice.hasFile || voice.saved > 0 || voice.busy {
                DesktopSpeechRows(mac: controller)
            }
        }
        .home(.screenSteps)
        KitFooter(
            text: assistant.failure ?? "Ask looks for exact names first. An optional model can suggest a control "
                + "from the front window. " + controller.ask.services.preferences.approval.promise
        )
        .sheet(isPresented: $isAsking) {
            AskConsentSheet(controller: controller)
                .presentationPreventsAppTermination(false)
        }
    }

    @ViewBuilder fileprivate var confidence: some View {
        let value = Binding<Int>(get: { assistant.confidence }, set: { number in
            guard number != assistant.confidence else { return }
            controller.interruptAsk(.stopped)
            assistant.setConfidence(number)
        })
        KitRow(
            title: "Suggestion Threshold",
            subtitle: "Raise the threshold for fewer suggestions. It measures how strongly the model favors a choice."
        ) {
            VStack(spacing: 5) {
                Menu("\(assistant.confidence)%") {
                    Button("More suggestions · 60%") { value.wrappedValue = 60 }
                    Button("Balanced · \(AskAssistant.standardConfidence)%") {
                        value.wrappedValue = AskAssistant.standardConfidence
                    }
                    Button("Cautious · 95%") { value.wrappedValue = 95 }
                }
                Slider(
                    value: Binding(
                        get: { Double(value.wrappedValue) },
                        set: { value.wrappedValue = Int($0.rounded()) }
                    ),
                    in: 50 ... 99,
                    step: 1
                )
                .accessibilityLabel("Suggestion threshold")
                .accessibilityValue("\(assistant.confidence)%")
            }
            .frame(width: 122)
        }
        KitRow(
            title: "Prepare the Model at Startup",
            subtitle: "Run the Calendar sample when Ask starts for a faster first request. Uses more memory."
        ) {
            Toggle("Prepare the Model at Startup", isOn: Binding(
                get: { assistant.preparesOnStart }, set: { assistant.setPreparingOnStart($0) }
            )).labelsHidden().toggleStyle(.switch)
        }
        KitRow(title: "Test on This Mac", subtitle: assistant.sample.rawValue) {
            if assistant.sample == .running {
                ProgressView().controlSize(.small)
                Button("Cancel") { assistant.stopSample() }.buttonStyle(.kit())
            } else {
                Button("Try Sample") { assistant.runSample() }.buttonStyle(.kit())
            }
        }
    }

    private var shortcutPicker: some View {
        let shortcut = controller.ask.services.shortcut
        let message = shortcut.unavailable ? "That shortcut is in use. Choose another."
            : "Open Ask from any app. Press again during a request to stop. Off during a session."
        return KitRow(title: "Ask Vetro Shortcut", subtitle: message) {
            Picker("Ask Vetro Shortcut", selection: Binding(
                get: { shortcut.selection },
                set: { shortcut.select($0, on: controller) }
            )) {
                ForEach(DesktopShortcut.Key.choices, id: \.self) { key in
                    Text(verbatim: key.title).tag(key)
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
        }
    }

    private var typingShortcut: some View {
        let shortcut = controller.ask.services.shortcut
        let message = shortcut.typingUnavailable || shortcut.unavailable
            ? "This shortcut is unavailable. Check the Ask shortcut."
            : "Add Option to the Ask shortcut to type during a review. Resume keeps the original request."
        return KitRow(title: "Pause and Type", subtitle: message) {
            Toggle("Pause and Type", isOn: Binding(
                get: { shortcut.typingEnabled },
                set: { shortcut.enableTyping($0, on: controller) }
            ))
            .labelsHidden().toggleStyle(.switch)
        }
    }

    fileprivate var modelPicker: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "scope", tint: .blue),
            title: "Command Model",
            subtitle: "Rules come first. A model helps with other words. Speech has its own setting."
        ) {
            Picker("Command Model", selection: Binding(
                get: { assistant.provider },
                set: { controller.chooseAskProvider($0) }
            )) {
                ForEach(AskProvider.allCases, id: \.self) { provider in
                    Text(provider.title).tag(provider)
                        .disabled(provider == .downloaded && !assistant.hasDownload)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
    }

    private var showOnlyToggle: some View {
        KitRow(title: "Show Only", subtitle: "Highlight the control so you can tap it yourself.") {
            Toggle("Show Only", isOn: Binding(
                get: { assistant.showOnly },
                set: { controller.showAskTargetsOnly($0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
        }
    }

    fileprivate var download: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "cpu", tint: .indigo),
            title: AskProvider.downloaded.title,
            subtitle: downloadStatus
        ) {
            if let progress = assistant.progress {
                ProgressView(value: Double(progress), total: 100)
                    .frame(width: 70)
                Button(progress == 100 ? "Cancel" : "Pause") { assistant.cancel() }
                    .buttonStyle(.kit())
            } else if assistant.hasFile || assistant.savedBytes > 0 {
                if !assistant.hasDownload, assistant.savedBytes > 0, controller.ask.isOn {
                    Button("Resume") { assistant.download() }
                        .buttonStyle(.kit(.prominent))
                        .accessibilityIdentifier("ask.download.resume")
                }
                Button(assistant.hasFile ? "Remove" : "Discard") {
                    if assistant.provider == .downloaded { controller.chooseAskProvider(.exact) }
                    assistant.remove()
                }
                .buttonStyle(.kit())
            } else {
                Button("Download") { assistant.download() }
                    .buttonStyle(.kit())
            }
        }
    }

    private var downloadStatus: String {
        if let progress = assistant.progress {
            if progress == 100 { return "Verifying and running a sample…" }
            return assistant.hasDownload
                ? "Updating… \(progress)% · Current model available" : "Downloading… \(progress)%"
        }
        if assistant.savedBytes > 0, !assistant.hasDownload {
            return "Paused · \(assistant.savedSize) of \(AskAssistant.downloadSize) saved"
        }
        if assistant.hasFile {
            if assistant.provider == .downloaded { return "In use on this Mac." }
            return assistant.hasDownload ? "Saved on this Mac. Select it above to use it."
                : "Remove the incomplete file and download it again."
        }
        return "Optional · \(AskAssistant.downloadSize) from Hugging Face · Apache 2.0"
    }
}

struct AskConsentSheet: View {
    let controller: HostSessionController
    @Environment(\.dismiss) private var dismiss

    private static let facts = [
        (
            "eye",
            "When you ask here or on your phone, this Mac reads the names of buttons, links, tabs, switches and "
                + "fields in the front window. It also reads the text of an open question."
        ),
        (
            "eye.slash",
            "Reading document text or a window image needs separate permission each time on the Mac. "
                + "Ask skips password fields."
        ),
        (
            "desktopcomputer",
            "Exact names work offline. If you choose a model, it compares your request with names on this Mac."
        ),
        (
            "folder",
            "On this Mac you can ask to open or switch apps, move a window or organize files. You choose the folder "
                + "and review the filenames before Vetro moves them. It skips subfolders."
        ),
        (
            "clock.arrow.circlepath",
            "The Mac remembers your last 12 requests for up to five quiet minutes, so you can say “put it on the "
                + "right”. A lock or a closed bar removes them."
        ),
        ("iphone", "A phone sees matches for its own request. A connected tool sees only what you choose to share."),
        (
            "hand.raised",
            "This Mac does only steps that it knows, such as a tab, a menu, a switch or Next Page. For each other "
                + "button, Vetro shows the place and you click or tap it."
        ),
        (
            "nosign",
            "Ask never works in System Settings and in the terminals and password apps that Vetro knows."
        ),
        (
            "exclamationmark.triangle",
            "The name of a button can hide what it does. Look at each step before you approve it."
        )
    ]

    var body: some View {
        if controller.ask.isOn {
            AskSetupGuide(mac: controller)
        } else {
            consent
        }
    }

    private var consent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Let Vetro Read the Screen for Ask?")
                .font(.headline)
            ForEach(Self.facts, id: \.0) { symbol, text in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol)
                        .foregroundStyle(palette.textSecondary.color)
                        .frame(width: 20)
                    Text(text)
                        .kitType(.detail)
                        .foregroundStyle(palette.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.kit())
                    .keyboardShortcut(.cancelAction)
                Button("Turn On") {
                    Task { await controller.ask.services.desktop.turnOn(on: controller) }
                }
                .buttonStyle(.kit(.consent))
            }
        }
        .kitWindow(width: 520)
    }
}

struct AskSetupGuide: View {
    enum Step: String, CaseIterable {
        case access = "Access", model = "Local model", practice = "Try it"

        var title: String {
            switch self {
            case .access: "Choose what Vetro can see"
            case .model: "Choose how Vetro finds a step"
            case .practice: "Start with a highlight"
            }
        }
    }

    let mac: HostSessionController
    @State var step = Step.access
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var access = false
    @State private var screen = false
    @State private var microphone = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                DesktopMark(side: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask Vetro on This Mac").foregroundStyle(palette.textSecondary.color)
                    Text(verbatim: step.title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.kit()).keyboardShortcut(.cancelAction)
            }
            Picker("Setup step", selection: $step) {
                ForEach(Step.allCases, id: \.self) { item in Text(verbatim: item.rawValue).tag(item) }
            }
            .labelsHidden().pickerStyle(.segmented)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch step {
                    case .access: permissions
                    case .model: models
                    case .practice: practice
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(2)
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(step)
            .animation(KitMotion.quick.animation(reduceMotion: reduceMotion), value: step)
            actions
        }
        .kitWindow(width: 560, height: 484)
        .task {
            repeat {
                await mac.lookAtPermissions(alsoInANewStart: false)
                access = mac.accessibilityPermission == .allowed
                screen = mac.screenRecordingPermission == .allowed
                microphone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            } while await (try? Task.sleep(for: .seconds(1))) != nil
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("You can use Ask without a phone. Start with Accessibility and add other access when you need it.")
            KitCard {
                permission(.accessibility, allowed: access, detail: "Find controls and review actions in allowed apps.")
                permission(.screenRecording, allowed: screen, detail: "Optional for picture search and previews.")
                KitRow(title: "Microphone", subtitle: "Optional. Click the mic in Ask to start dictation.") {
                    Text(microphone ? "Allowed" : "Set up later").foregroundStyle(palette.textSecondary.color)
                }
            }
            Text("After a change of the screen permission, macOS can ask you to reopen Vetro.")
                .foregroundStyle(palette.textSecondary.color).font(.callout)
        }
    }

    private func permission(_ permission: HostPermission, allowed: Bool, detail: String) -> some View {
        KitRow(glyph: permission.glyph, title: permission.function.title, subtitle: detail) {
            if allowed {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(palette.textReady.color)
            } else {
                Button(mac.permissionStep(permission).title) { mac.openSystemSettings(for: permission) }
                    .buttonStyle(.kit())
            }
        }
    }

    private var models: some View {
        let settings = AskSection(controller: mac)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Exact names work immediately. A model can suggest related controls, steps or rows of text.")
            KitCard {
                settings.modelPicker
                settings.download
                DesktopVisionRow(mac: mac)
                DesktopSpeechRows(mac: mac)
                if mac.ask.services.assistant.provider == .downloaded { settings.confidence }
            }
            Text(mac.ask.services.assistant.failure ?? mac.ask.services.assistant.availability)
                .font(.callout).foregroundStyle(palette.textSecondary.color)
        }
    }

    private var practice: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Try Explore in a familiar app. Vetro can point to a control without pressing it.")
            Label("Open the bar below and bring a window to the front.", systemImage: "macwindow.on.rectangle")
            Label("Ask “Where is Search?” or choose Try Explore.", systemImage: "text.magnifyingglass")
            Label("Select a name to see its location. Press Escape to stop.", systemImage: "scope")
            Label("Click the microphone and say “Open Notes and put it on the left”.", systemImage: "mic")
            Text("Use Review & Act to make a change. Every action needs your approval.")
                .foregroundStyle(palette.textSecondary.color).font(.callout)
        }
        .padding(16).background(palette.textAction.color.opacity(0.07), in: .rect(cornerRadius: KitRadius.outer))
    }

    private var actions: some View {
        HStack {
            if step != .access {
                Button("Back") { step = step == .practice ? .model : .access }.buttonStyle(.kit())
            }
            Spacer()
            if step == .practice {
                Button("Open Ask Vetro") {
                    dismiss()
                    mac.ask.services.panel.show(mac)
                    mac.ask.services.panel.bar.options = true
                }
                .buttonStyle(.kit(.prominent))
                .disabled(!mac.ask.isOn || mac.activeSessionID != nil)
            } else {
                Button(step == .access ? "Choose a Model" : "Try It") {
                    step = step == .access ? .model : .practice
                }.buttonStyle(.kit(.prominent))
            }
        }
    }
}
