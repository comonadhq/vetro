import SwiftUI

struct AskPane: View {
    enum Page: Identifiable {
        case setup, microphone, skippedApps, assistants, advanced

        var id: Self { self }
    }

    let controller: HostSessionController
    @State var page: Page?

    private var services: HostAskServices { controller.ask.services }
    private var options: DesktopPreferences { services.preferences }
    private var isOn: Bool { controller.ask.isOn }

    var body: some View {
        KitPage {
            KitSectionHeader(title: "Talk or Type to This Mac")
            KitCard {
                askRow.home(.screenSteps)
                DesktopApprovalRow(mac: controller, options: options).disabled(!isOn).home(.askApproval)
                microphoneRow.disabled(!isOn).home(.askMicrophone)
                AskShortcutRow(controller: controller).disabled(!isOn).home(.askShortcut)
                skippedAppsRow.disabled(!isOn).home(.askSkippedApps)
            }
            KitFooter(text: "\(AskBeta.line) It looks for exact names first, which works offline and needs no model.")
            KitCard {
                assistantsRow.home(.askAssistants)
                KitRow(
                    glyph: KitRowGlyph(systemImage: "slider.horizontal.3", tint: .gray),
                    title: HostFunction.askAdvanced.title,
                    subtitle: "Models, listening, replies, the highlight, skills and history."
                ) {
                    Button("Open…") { page = .advanced }.buttonStyle(.kit()).accessibilityLabel("Open Advanced")
                }
                .home(.askAdvanced)
            }
        }
        .sheet(item: $page) { page in
            sheet(page).presentationPreventsAppTermination(false)
        }
    }

    @ViewBuilder private func sheet(_ page: Page) -> some View {
        switch page {
        case .setup: AskConsentSheet(controller: controller)
        case .microphone: AskMicrophoneSheet(mac: controller, options: options)
        case .skippedApps: AskSkippedAppsSheet(mac: controller, options: options)
        case .assistants: AskAssistantsSheet(mac: controller)
        case .advanced: AskAdvancedSheet(mac: controller, options: options)
        }
    }

    private var askRow: some View {
        let next = AskNextStep(controller)
        return KitRow(
            glyph: KitRowGlyph(systemImage: "sparkle.magnifyingglass", tint: .purple),
            title: HostFunction.screenSteps.title,
            isBeta: true,
            subtitle: next.line
        ) {
            switch next {
            case .stopRequest:
                Button("Stop") { controller.interruptAsk(.stopped) }
                    .buttonStyle(.kit()).accessibilityLabel("Stop Request")
            case .allowAccess, .allowMoreApps:
                Button("Set Up…") { page = .setup }.buttonStyle(.kit(.prominent))
            case .turnOn, .ready:
                EmptyView()
            }
            Toggle(HostFunction.screenSteps.title, isOn: Binding(
                get: { isOn },
                set: { wantsAsk in
                    if wantsAsk { page = .setup } else { controller.turnAsk(false) }
                }
            ))
            .labelsHidden().toggleStyle(.switch)
            .accessibilityIdentifier("ask.switch")
        }
    }

    private var assistantsRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "terminal.fill", tint: .gray),
            title: HostFunction.askAssistants.title,
            subtitle: services.link.connected
                ? services.link.accessSummary : "Steps for Codex, OpenCode, Claude Code, Cursor and Visual Studio Code."
        ) {
            Button("Set Up…") { page = .assistants }
                .buttonStyle(.kit()).accessibilityLabel("Set Up an Assistant")
                .accessibilityIdentifier("ask.assistants")
        }
    }

    private var microphoneRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "mic.fill", tint: .teal),
            title: HostFunction.askMicrophone.title,
            subtitle: options.voiceSummary
        ) {
            Button("Change…") { page = .microphone }
                .buttonStyle(.kit()).accessibilityLabel("Change Microphone and Language")
        }
    }

    private var skippedAppsRow: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "nosign", tint: .gray),
            title: HostFunction.askSkippedApps.title,
            subtitle: DesktopPreferences.skippedLine(blocked: options.blocked.count, guided: options.guided.count)
        ) {
            Button("Choose…") { page = .skippedApps }
                .buttonStyle(.kit()).accessibilityLabel("Choose Apps That Ask Skips")
        }
    }
}

enum AskNextStep: Equatable {
    case turnOn, stopRequest, allowAccess, allowMoreApps, ready

    @MainActor
    init(_ mac: HostSessionController) {
        self.init(isOn: mac.ask.isOn, hasRequest: mac.ask.task != nil, access: mac.accessibilityPermission)
    }

    init(isOn: Bool, hasRequest: Bool, access: HostPermissionStatus) {
        self = switch (isOn, hasRequest, access) {
        case (false, _, _): .turnOn
        case (true, true, _): .stopRequest
        case (true, false, .notAllowed): .allowAccess
        case (true, false, .someApps): .allowMoreApps
        case (true, false, .allowed), (true, false, .unchecked): .ready
        }
    }

    var line: String {
        switch self {
        case .turnOn: "Off. This Mac reads no screen for Ask."
        case .stopRequest: "Vetro works on a request from your phone."
        case .allowAccess: "On, but Vetro needs Accessibility to find buttons."
        case .allowMoreApps: "On, but Vetro can control only some apps."
        case .ready: "On. Say or type what you want, and Vetro finds the step."
        }
    }
}

extension DesktopPreferences {
    var voiceSummary: String {
        let choices = microphoneChoices
        let microphone = choices.missing?.title ?? (input.isEmpty ? choices.automaticTitle : inputName)
        let spoken = language.isEmpty ? "System language" : DictationLanguages.title(of: language)
        return "\(microphone) · \(spoken)"
    }

    static func skippedLine(blocked: Int, guided: Int) -> String {
        let chosen = switch blocked {
        case 0: "Always System Settings, password apps and terminals."
        case 1: "1 app that you chose, and always System Settings, password apps and terminals."
        default: "\(blocked) apps that you chose, and always System Settings, password apps and terminals."
        }
        return switch guided {
        case 0: chosen
        case 1: chosen + " Vetro only points in 1 more."
        default: chosen + " Vetro only points in \(guided) more."
        }
    }
}

private struct AskShortcutRow: View {
    let controller: HostSessionController

    private var shortcut: DesktopShortcut { controller.ask.services.shortcut }

    var body: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "command", tint: .gray),
            title: HostFunction.askShortcut.title,
            subtitle: shortcut.line(for: controller.ask.services.preferences.listening)
        ) {
            Picker(HostFunction.askShortcut.title, selection: Binding(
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
}
