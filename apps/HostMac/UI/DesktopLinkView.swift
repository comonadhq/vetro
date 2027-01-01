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
    @State private var options = DesktopLink.Options()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(HostFunction.askAssistants.title, systemImage: "link").kitType(.question)
            if let target {
                Text(
                    "Connect one assistant to \(target.app.name). "
                        + "Go to another app or click the link icon to disconnect."
                )
                Picker("Assistant", selection: $options.client) {
                    Text("Any assistant").tag(DesktopClient?.none)
                    ForEach(DesktopClient.allCases, id: \.self) { item in
                        Text(verbatim: item.rawValue).tag(Optional(item))
                    }
                }
                Text("An assistant supplies its own name and can share data with other services. Review each request.")
                    .font(.callout).foregroundStyle(palette.textSecondary.color)
                Picker("Disconnect after", selection: $options.minutes) {
                    Text("1 minute").tag(1)
                    Text("5 minutes").tag(5)
                    Text("10 minutes").tag(10)
                }
                AskCheckbox(
                    title: DesktopLink.Permission.images.rawValue,
                    line: "The assistant can ask for a picture of this window, and you see it first.",
                    isOn: $options.images
                )
                .disabled(!mac.screenRecordingChecker.isScreenRecordingGranted())
                AskCheckbox(
                    title: DesktopLink.Permission.actions.rawValue,
                    line: "The assistant can propose steps in this app, and you click each one.",
                    isOn: Binding(get: { !readOnly }, set: { readOnly = !$0 })
                )
                .disabled(
                    mac.ask.services.assistant.showOnly || mac.ask.services.preferences
                        .guideOnly(target.app.bundleID.value)
                )
                if !readOnly {
                    AskCheckbox(
                        title: DesktopLink.Permission.destinations.rawValue,
                        line: "A proposed step can open an app or a web page.",
                        isOn: $options.destinations
                    )
                    AskCheckbox(
                        title: DesktopLink.Permission.drawing.rawValue,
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
            Button("Set Up an Assistant…") {
                close()
                HostSettingsDoor.main.route = HostSettingsRoute(.askAssistants)
                HostSettingsDoor.main.open()
            }
            .buttonStyle(.kit())
        }
        .frame(width: 348, alignment: .leading).padding(18)
        .onAppear { target = mac.ask.services.desktop.availableTarget(on: mac) }
    }
}

struct DesktopShareView: View {
    let mac: HostSessionController
    let controls: [ScreenControl]

    var body: some View {
        Text("Share these control names?").kitType(.question)
        Text("A connected assistant can send these names to another service. Each reference expires in 30 seconds.")
            .foregroundStyle(palette.textSecondary.color)
        ForEach(controls) { control in
            Label { Text(verbatim: control.name) } icon: { Image(systemName: control.symbol) }
        }
        Button(controls.count == 1 ? "Share 1 Control Name" : "Share \(controls.count) Control Names") {
            Task { await mac.ask.services.link.share(on: mac) }
        }.buttonStyle(.kit(.consent))
    }
}
