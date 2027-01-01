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
                    detail: Text("For example: “Use Vetro to look at the Preview window and go to the next page.”"),
                    state: .now
                )
                KitStepRow(
                    3,
                    of: 3,
                    title: Text("Click the App, Then Connect"),
                    detail: Text(
                        (mac.ask.isOn ? "" : "Turn on Ask Vetro in Settings first. ")
                            + "Click a window of that app and open Ask Vetro. In its menu ⋯, choose Connect an "
                            + "Assistant… and then Connect. The request waits 2 minutes for you. To let the "
                            + "assistant do more than look, turn on Allow proposals for actions there."
                    ),
                    state: .now
                )
            }
            KitFooter(text: client.careLine(setup))
            KitFooter(
                text: "A connection is for one app. It ends after 10 minutes at most, when you go to another app, or "
                    + "when this Mac locks. Vetro never works in System Settings, and in the terminals and password "
                    + "apps that it knows."
            )
        }
    }
}

private struct AskAssistantSetupStep: View {
    let client: DesktopClient
    let link: DesktopLink
    let setup: DesktopToolSetup
    @State private var hasCopied = false

    private var commands: DesktopClient.Commands? { client.commands(helper: setup.path) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            KitStepRow(
                1,
                of: 3,
                title: Text("Add Vetro to \(client.rawValue)"),
                detail: commands == nil
                    ? Text("Vetro adds one entry to the settings of \(client.rawValue). You see it first.")
                    : Text("Paste this line in Terminal and press Return."),
                state: .now
            ) {
                if let commands {
                    Button(hasCopied ? "Copied" : "Copy Command") { hasCopied = copy(commands.add) }
                        .buttonStyle(.kit(.prominent))
                        .accessibilityIdentifier("ask.assistants.copy")
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                if let commands {
                    Text(verbatim: commands.add)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.inner))
                }
                if client.settingsFile != nil {
                    DesktopClientView(client: client, link: link, setup: setup)
                }
            }
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.bottom, 14)
            .id(client)
        }
        .onChange(of: client) { hasCopied = false }
    }

    private func copy(_ text: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }
}

extension DesktopClient {
    func careLine(_ setup: DesktopToolSetup) -> String {
        guard let commands = commands(helper: setup.path) else {
            return "To remove Vetro from \(rawValue), choose Add or Remove again."
        }
        let remove = commands.remove.map { "To remove Vetro, use “\($0)”." }
            ?? "To remove Vetro, delete its entry in ~/.config/opencode/opencode.json or opencode.jsonc."
        return "To check, use “\(commands.check)”. \(remove)"
    }
}

struct DesktopToolSetup {
    let bundle: String
    var path: String { bundle + AgentHookSettings.helperPath }
}
