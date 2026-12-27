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
                modelPicker
                showOnlyToggle
                KitRow(
                    title: "Read Button Labels in the Picture",
                    subtitle: "If a button has no name, Vetro can read its image on this Mac and show where to tap."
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
            if controller.ask.isOn || assistant.hasFile || assistant.progress != nil {
                download
            }
        }
        .home(.screenSteps)
        KitFooter(
            text: assistant.failure ?? "Ask looks for exact names first. An optional model can suggest a control "
                + "from the front window. You select the suggestion and approve each action on your device."
        )
        .sheet(isPresented: $isAsking) {
            AskConsentSheet(controller: controller)
                .presentationPreventsAppTermination(false)
        }
    }

    private var modelPicker: some View {
        KitRow(title: "Match Controls With", subtitle: "All requests run on this Mac.") {
            Picker("Match Controls With", selection: Binding(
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
        KitRow(title: AskProvider.downloaded.title, subtitle: downloadStatus) {
            if let progress = assistant.progress {
                ProgressView(value: Double(progress), total: 100)
                    .frame(width: 70)
                Button("Cancel") { assistant.cancel() }
                    .buttonStyle(.kit())
            } else if assistant.hasFile {
                Button("Remove") {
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
            return progress == 100 ? "Checking the file…" : "Downloading… \(progress)%"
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
            "When you ask on your phone, this Mac reads the names of the buttons, links, tabs, switches and "
                + "fields in the front window. It also reads the text of an open question."
        ),
        ("eye.slash", "It reads no document, no text in a field and no password field."),
        (
            "desktopcomputer",
            "Exact names work offline. If you choose a model, it compares your request with names on this Mac."
        ),
        ("iphone", "Your device gets the app and matching controls. A model can suggest the wrong one."),
        (
            "hand.raised",
            "This Mac does only steps that it knows, such as a tab, a menu, a switch or Next Page. For each other "
                + "button, your phone shows the place and you tap it."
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
        VStack(alignment: .leading, spacing: 14) {
            Text("Let Vetro Read the Screen for Ask?")
                .font(.headline)
            ForEach(Self.facts, id: \.0) { symbol, text in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: symbol)
                        .foregroundStyle(palette.textSecondary.color)
                        .frame(width: 20)
                    Text(text)
                        .font(.subheadline)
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
                    controller.turnAsk(true)
                    dismiss()
                }
                .buttonStyle(.kit(.prominent))
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
