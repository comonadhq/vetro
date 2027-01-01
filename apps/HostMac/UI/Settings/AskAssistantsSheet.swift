import AgentHook
import SwiftUI

private let palette = KitPalette.standard

struct AskAssistantsSheet: View {
    let mac: HostSessionController
    var setup = DesktopToolSetup(bundle: Bundle.main.bundlePath)
    @State var client = DesktopClient.codex

    private var link: DesktopLink { mac.ask.services.link }

    var body: some View {
        AskSheet(title: HostFunction.askAssistants.title, width: 640) {
            Text(
                "An assistant on this Mac can ask Vetro to look at one app and to propose a step. You review each "
                    + "request. What you share can go to the AI service of the assistant."
            )
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
            if let front = link.front {
                KitCard {
                    KitRow(title: front.app.name, subtitle: link.accessSummary) {
                        Button("Disconnect") { link.disconnect() }.buttonStyle(.kit())
                    }
                }
            }
            Picker("Assistant", selection: $client) {
                ForEach(DesktopClient.allCases, id: \.self) { Text(verbatim: $0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("ask.assistants.client")
            KitPlate {
                AskAssistantSetupStep(client: client, link: link, setup: setup)
                AskCommandStep(
                    number: 2,
                    title: "Start a New Session and Ask",
                    detail: client.startLine(setup),
                    command: client.commands(setup)?.start
                )
                .id(client)
                KitStepRow(
                    3,
                    of: 3,
                    title: Text("Click the App, Then Connect"),
                    detail: Text(
                        (mac.ask.isOn ? "" : "Turn on Ask Vetro in Settings first. ")
                            + "Click a window of that app and open Ask Vetro. In its menu ⋯, choose Connect an "
                            + "Assistant…, and turn on \(DesktopLink.Permission.actions.rawValue) if it must do more "
                            + "than look. Then click Connect. The request waits 2 minutes for you."
                    ),
                    state: .now
                )
            }
            KitFooter(text: client.careLine(setup))
            KitFooter(
                text: "A connection is for one app. It ends after 10 minutes at most, when this Mac locks, or when you "
                    + "go to another app, also to answer a question in Terminal. Vetro never works in System Settings, "
                    + "and in the terminals and password apps that it knows."
            )
        }
    }
}

private struct AskAssistantSetupStep: View {
    let client: DesktopClient
    let link: DesktopLink
    let setup: DesktopToolSetup

    private var title: String { "Add Vetro to \(client.rawValue)" }

    var body: some View {
        switch client.setup(helper: setup.path) {
        case let .commands(commands):
            AskCommandStep(
                number: 1,
                title: title,
                detail: "Paste this line in Terminal and press Return."
                    + (client == .openCode ? " This needs OpenCode 2." : ""),
                command: commands.add
            )
            .id(client)
        case .file:
            VStack(alignment: .leading, spacing: 0) {
                AskCommandStep(
                    number: 1,
                    title: title,
                    detail: "Vetro adds one entry to the settings of \(client.rawValue). You see it first.",
                    command: nil
                )
                DesktopClientView(client: client, link: link, setup: setup)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.bottom, 14)
            }
            .id(client)
        }
    }
}

private struct AskCommandStep: View {
    let number: Int
    let title: String
    let detail: String
    let command: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            KitStepRow(number, of: 3, title: Text(verbatim: title), detail: Text(verbatim: detail), state: .now) {
                if let command { CopyCommandButton(title: title, command: command) }
            }
            if let command {
                Text(verbatim: command)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.inner))
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.bottom, 14)
            }
        }
    }
}

private struct CopyCommandButton: View {
    let title: String
    let command: String
    @State private var hasCopied = false

    var body: some View {
        Button(hasCopied ? "Copied" : "Copy Command") {
            NSPasteboard.general.clearContents()
            hasCopied = NSPasteboard.general.setString(command, forType: .string)
        }
        .buttonStyle(.kit())
        .accessibilityLabel(hasCopied ? "Copied" : "Copy Command, \(title)")
    }
}

extension DesktopClient {
    func commands(_ setup: DesktopToolSetup) -> Commands? {
        if case let .commands(commands) = self.setup(helper: setup.path) { commands } else { nil }
    }

    func startLine(_ setup: DesktopToolSetup) -> String {
        let example = "For example, ask: “Use Vetro to look at the Preview window and zoom in.”"
        guard commands(setup)?.start != nil else { return example }
        return "With this line, it asks no question in Terminal while you work in the app. You still review each "
            + "request here. \(example)"
    }

    func careLine(_ setup: DesktopToolSetup) -> String {
        switch self.setup(helper: setup.path) {
        case let .commands(commands):
            let remove = commands.remove.map { "To remove Vetro, use “\($0)”." }
                ?? "To remove Vetro, delete its entry in ~/.config/opencode/opencode.json or opencode.jsonc."
            return "To check, use “\(commands.check)”. \(remove)"
        case .file:
            return "To remove Vetro from \(rawValue), choose Add or Remove for Me again."
        }
    }
}

struct DesktopToolSetup {
    let bundle: String
    var path: String { bundle + AgentHookSettings.helperPath }
}
