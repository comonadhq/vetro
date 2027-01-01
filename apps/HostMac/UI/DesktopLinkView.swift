import AccessibilityReader
import AgentHook
import AskEngine
import SwiftUI

private let palette = KitPalette.standard

struct DesktopLinkView: View {
    let mac: HostSessionController
    let close: () -> Void
    @State private var target: FrontApp?
    @State private var readOnly = true
    @State private var copied: String?
    @State private var options = DesktopLink.Options()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Local Tool Access", systemImage: "link").kitType(.question)
            if let target {
                Text(
                    "Connect one local MCP tool to \(target.app.name) for this session. "
                        + "Switch apps or click the link icon to disconnect."
                )
                Picker("Reported app", selection: $options.client) {
                    Text("Any app").tag(DesktopClient?.none)
                    ForEach(DesktopClient.allCases, id: \.self) { item in
                        Text(verbatim: item.rawValue).tag(Optional(item))
                    }
                }
                Text("Apps supply their own names and can share data with other services. Review each request.")
                    .font(.callout).foregroundStyle(palette.textSecondary.color)
                Picker("Disconnect after", selection: $options.minutes) {
                    Text("1 minute").tag(1)
                    Text("5 minutes").tag(5)
                    Text("10 minutes").tag(10)
                }
                AskCheckbox(
                    title: "Allow window image requests",
                    line: "The tool can ask for a picture of this window, and you see it first.",
                    isOn: $options.images
                )
                .disabled(!mac.screenRecordingChecker.isScreenRecordingGranted())
                AskCheckbox(
                    title: "Allow proposals for actions",
                    line: "The tool can propose steps in this app, and you click each one.",
                    isOn: Binding(get: { !readOnly }, set: { readOnly = !$0 })
                )
                .disabled(
                    mac.ask.services.assistant.showOnly || mac.ask.services.preferences
                        .guideOnly(target.app.bundleID.value)
                )
                if !readOnly {
                    AskCheckbox(
                        title: "Open apps and HTTPS links",
                        line: "A proposed step can open an app or a web page.",
                        isOn: $options.destinations
                    )
                    AskCheckbox(
                        title: "Draw inside a canvas",
                        line: "A proposed step can draw in a drawing area of this app.",
                        isOn: $options.drawing
                    )
                }
                Button("Connect to \(target.app.name)") {
                    mac.ask.services.link.connect(on: mac, to: target, readOnly: readOnly, options: options)
                    if mac.ask.services.link.connected { close() }
                }.buttonStyle(.kit(.consent))
                if mac.ask.services.link.failed { Text("Connection unavailable. Check for another copy of Vetro.") }
            } else {
                Text("Bring the app you want to share to the front.")
            }
            Divider()
            configuration
        }
        .frame(width: 348, alignment: .leading).padding(18)
        .onAppear { target = mac.ask.services.desktop.availableTarget(on: mac) }
    }

    private var configuration: some View {
        let setup = DesktopToolSetup(bundle: Bundle.main.bundlePath)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Set up an MCP app").font(.headline)
            DesktopClientView(link: mac.ask.services.link, setup: setup)
            HStack {
                Button("Copy JSON") { copy(setup.configuration, confirmation: "Copied JSON") }
                Button("Copy Command") { copy(setup.command, confirmation: "Copied command") }
                if let copied { Text(verbatim: copied).font(.caption).foregroundStyle(palette.textSecondary.color) }
            }
        }
    }

    private func copy(_ value: String?, confirmation: String) {
        guard let value else {
            copied = "Unavailable"
            return
        }
        let board = NSPasteboard.general
        board.clearContents()
        copied = board.setString(value, forType: .string) ? confirmation : "Copy failed"
    }
}

struct DesktopToolSetup {
    let bundle: String
    var path: String { bundle + AgentHookSettings.helperPath }
    var command: String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "' --mcp" }

    var configuration: String? {
        let server: [String: Any] = ["command": path, "args": ["--mcp"]]
        let config = ["mcpServers": ["vetro": server]]
        guard let data = try? JSONSerialization.data(
            withJSONObject: config,
            options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        ) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

struct DesktopShareView: View {
    let mac: HostSessionController
    let controls: [ScreenControl]

    var body: some View {
        Text("Share these control names?").kitType(.question)
        Text("A connected tool can send these names to another service. Each reference expires in 30 seconds.")
            .foregroundStyle(palette.textSecondary.color)
        ForEach(controls) { control in
            Label { Text(verbatim: control.name) } icon: { Image(systemName: control.symbol) }
        }
        Button(controls.count == 1 ? "Share 1 Control Name" : "Share \(controls.count) Control Names") {
            Task { await mac.ask.services.link.share(on: mac) }
        }.buttonStyle(.kit(.consent))
    }
}
