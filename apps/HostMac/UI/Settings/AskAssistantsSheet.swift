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
                KitStepRow(
                    2,
                    of: 3,
                    title: Text("Start a New Session and Ask"),
                    detail: Text("For example: “Use Vetro to look at the Preview window and zoom in.”"),
                    state: .now
                )
                KitStepRow(
                    3,
                    of: 3,
                    title: Text("Click the App, Then Connect"),
                    detail: Text(
                        (mac.ask.isOn ? "" : "Turn on Ask Vetro in Settings first. ")
                            + "Click a window of that app and open Ask Vetro. In its menu ⋯, choose Connect an "
                            + "Assistant…. For more than a look, turn on Allow proposals for actions. Then click "
                            + "Connect. The request waits 2 minutes for you."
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch client.setup(helper: setup.path) {
            case let .commands(commands):
                row(detail: "Paste this line in Terminal and press Return.") { CopyCommandButton(command: commands.add)
                }
                Text(verbatim: commands.add)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.inner))
                    .padding(.horizontal, KitMetrics.rowInset)
            case .file:
                row(detail: "Vetro adds one entry to the settings of \(client.rawValue). You see it first.") {}
                DesktopClientView(client: client, link: link, setup: setup)
                    .padding(.horizontal, KitMetrics.rowInset)
            }
        }
        .padding(.bottom, 14)
        .id(client)
    }

    private func row(detail: String, @ViewBuilder control: () -> some View) -> some View {
        KitStepRow(
            1,
            of: 3,
            title: Text("Add Vetro to \(client.rawValue)"),
            detail: Text(verbatim: detail),
            state: .now,
            control: control
        )
    }
}

private struct CopyCommandButton: View {
    let command: String
    @State private var hasCopied = false

    var body: some View {
        Button(hasCopied ? "Copied" : "Copy Command") {
            NSPasteboard.general.clearContents()
            hasCopied = NSPasteboard.general.setString(command, forType: .string)
        }
        .buttonStyle(.kit(.prominent))
        .accessibilityIdentifier("ask.assistants.copy")
    }
}

extension DesktopClient {
    func careLine(_ setup: DesktopToolSetup) -> String {
        switch self.setup(helper: setup.path) {
        case let .commands(commands):
            let remove = commands.remove.map { "To remove Vetro, use “\($0)”." }
                ?? "To remove Vetro, delete its entry in ~/.config/opencode/opencode.json or opencode.jsonc."
            let start = self == .claude
                ? " Start it with “claude --allowedTools mcp__vetro”. Then it asks no question in Terminal while you "
                + "work in the app." : ""
            return "To check, use “\(commands.check)”. \(remove)\(start)"
        case .file:
            return "To remove Vetro from \(rawValue), choose Add or Remove for Me again."
        }
    }
}

struct DesktopToolSetup {
    let bundle: String
    var path: String { bundle + AgentHookSettings.helperPath }
}
