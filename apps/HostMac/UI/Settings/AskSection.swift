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
                KitRow(
                    title: "Set Up Ask on This Mac",
                    subtitle: "Check access, the speech file and the key to talk."
                ) {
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

    @ViewBuilder private var confidence: some View {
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

    private var modelPicker: some View {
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

    private var download: some View {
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
