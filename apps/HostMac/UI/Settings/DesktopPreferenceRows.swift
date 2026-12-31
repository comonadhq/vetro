import AppKit
import SwiftUI
import UniformTypeIdentifiers

private let palette = KitPalette.standard

struct DesktopPreferenceRows: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @State private var showing = false

    var body: some View {
        KitRow(
            title: "Voice, Pointer & Privacy",
            subtitle: "Choose your microphone, customize highlights and exclude apps."
        ) {
            Button("Customize…") { showing = true }.buttonStyle(.kit())
                .sheet(isPresented: $showing) {
                    DesktopPreferencesView(mac: mac, options: options)
                }
        }
    }
}

struct DesktopPreferencesView: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @Environment(\.dismiss) private var dismiss
    @State var tab = 0

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                DesktopMark()
                Text("Ask Vetro").kitType(.question)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Picker("Settings", selection: $tab) {
                Text("Voice").tag(0)
                Text("Pointer").tag(1)
                Text("App Access").tag(2)
                Text("Requests").tag(3)
                Text("Skills").tag(5)
                Text("History").tag(4)
            }
            .pickerStyle(.segmented).labelsHidden()
            Form {
                switch tab {
                case 0: DesktopVoiceRows(mac: mac, options: options)
                case 1: pointer
                case 2: privacy
                case 3: requests
                case 5: DesktopSkillRows(mac: mac, skills: mac.ask.services.skills)
                default: DesktopHistoryRows(activity: options.activity)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .kitWindow(width: 535, height: max(400, min(710, (NSScreen.main?.visibleFrame.height ?? 820) - 100)))
    }

    private var pointer: some View {
        Section {
            DesktopPointerSample(options: options)
            Picker("Highlight", selection: $options.pointer) {
                ForEach(DesktopPreferences.Pointer.allCases, id: \.self) { style in
                    Text(verbatim: style.rawValue.capitalized).tag(style)
                }
            }
            Picker("Color", selection: $options.tint) {
                ForEach(DesktopPreferences.Tint.allCases, id: \.self) { tint in
                    Text(verbatim: tint.rawValue.capitalized).tag(tint)
                }
            }
            Slider(value: $options.thickness, in: 2 ... 6, step: 1) { Text("Line width") }
            Toggle("Glide between controls", isOn: $options.glide)
            Toggle("Use pointer position with the Ask shortcut", isOn: $options.pointing)
        } footer: {
            Text(
                "Point to a control, press the Ask shortcut and ask “What is this?” or “Click this”. "
                    + options.approval.promise
            )
            .foregroundStyle(palette.textSecondary.color)
        }
    }

    @ViewBuilder private var requests: some View {
        Section {
            Picker("After 30 seconds of inactivity", selection: $options.idleBar) {
                Text("Keep bar open").tag(DesktopPreferences.IdleBar.open)
                Text("Fold to icon").tag(DesktopPreferences.IdleBar.fold)
                Text("Hide").tag(DesktopPreferences.IdleBar.hide)
            }
            Toggle("Preview the next step automatically", isOn: $options.continuePlan)
        } footer: {
            Text(
                "Vetro looks for the next step after a verified change. After a button press it waits for "
                    + "the new controls to settle in the same window. " + options.approval.promise
            )
            .foregroundStyle(palette.textSecondary.color)
        }
        Section {
            Toggle("Measure response time on this Mac", isOn: $options.recordTimings)
            if let last = options.timings.last, let median = options.median {
                LabeledContent("Last lookup", value: "\(last) ms")
                LabeledContent("Median of \(options.timings.count) lookups", value: "\(median) ms")
                Button("Clear Measurements") { options.clearTimings() }
            }
        } footer: {
            Text(
                "Keep the last 20 lookup times in memory until you quit. "
                    + "Turning this off clears the measurements. Requests, app names and answers are excluded."
            )
            .foregroundStyle(palette.textSecondary.color)
        }
    }

    @ViewBuilder private var privacy: some View {
        let link = mac.ask.services.link
        Section {
            if let front = link.front {
                LabeledContent(front.app.name) {
                    Text(verbatim: link.accessSummary)
                    Button("Disconnect") { link.disconnect() }
                }
            }
            DesktopClientView(link: link, setup: DesktopToolSetup(bundle: Bundle.main.bundlePath))
        } header: {
            Text("Local MCP apps")
        } footer: {
            Text("Start a connection from the Ask bar. Each request needs your review.")
                .foregroundStyle(palette.textSecondary.color)
        }
        Section {
            Toggle("Offer a review for more native buttons", isOn: $options.advanced)
                .onChange(of: options.advanced) { mac.interruptAsk(.stopped) }
            Text(
                "For a named button, choose Review Press and check its effect. "
                    + "Web pages, dialogs and protected actions stay manual."
            )
            .font(.callout).foregroundStyle(palette.textSecondary.color)
        } header: {
            Text("Action review")
        }
        Section {
            accessList($options.guided, title: "Use Show Me in an App…")
        } header: {
            Text("Show Me only")
        } footer: {
            Text("Find controls and read results. Ask won’t act inside these apps on Mac or phone.")
                .foregroundStyle(palette.textSecondary.color)
        }
        Section {
            accessList($options.blocked, title: "Exclude an App…")
        } header: {
            Text("Excluded apps")
        } footer: {
            Text("Ask skips these apps. System dialogs, known password apps and terminals remain protected.")
                .foregroundStyle(palette.textSecondary.color)
        }
    }

    @ViewBuilder private func accessList(_ list: Binding<[String: String]>, title: String) -> some View {
        Button(title) {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.applicationBundle]
            panel.directoryURL = URL(filePath: "/Applications")
            panel.allowsMultipleSelection = false
            guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else {
                return
            }
            mac.interruptAsk(.stopped)
            mac.ask.services.link.disconnect()
            options.guided[id] = nil
            options.blocked[id] = nil
            list.wrappedValue[id] = url.deletingPathExtension().lastPathComponent
        }
        ForEach(list.wrappedValue.keys.sorted(), id: \.self) { identifier in
            HStack {
                VStack(alignment: .leading) {
                    Text(verbatim: list.wrappedValue[identifier] ?? identifier)
                    Text(verbatim: identifier).font(.caption).foregroundStyle(palette.textSecondary.color)
                }
                Spacer()
                Button("Remove") { list.wrappedValue[identifier] = nil }
            }
        }
    }
}

struct DesktopHistoryRows: View {
    let activity: DesktopActivity
    @State private var confirmClear = false

    var body: some View {
        Section {
            Picker("Keep local activity", selection: Binding(get: { activity.days }, set: activity.retain)) {
                Text("Off").tag(0)
                Text("1 day").tag(1)
                Text("7 days").tag(7)
                Text("30 days").tag(30)
            }
        } footer: {
            Text("Keep up to 100 action types, times and results on this Mac. Turning this off clears the list.")
                .foregroundStyle(palette.textSecondary.color)
        }
        .onAppear { activity.prune() }
        if activity.days > 0 {
            Section {
                if activity.items.isEmpty { Text("No recent actions.").foregroundStyle(palette.textSecondary.color) }
                ForEach(activity.items) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(verbatim: item.kind.rawValue)
                            Text(item.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption).foregroundStyle(palette.textSecondary.color)
                        }
                        Spacer()
                        Text(verbatim: item.result.rawValue).foregroundStyle(palette.textSecondary.color)
                    }
                }
            } header: {
                HStack {
                    Text("Recent actions")
                    Spacer()
                    Button("Clear…") { confirmClear = true }.disabled(activity.items.isEmpty)
                }
                .confirmationDialog("Clear activity on this Mac?", isPresented: $confirmClear) {
                    Button("Clear Activity", role: .destructive) { activity.clear() }
                }
            }
        }
    }
}

private struct DesktopPointerSample: View {
    let options: DesktopPreferences

    var body: some View {
        let target = CGRect(x: 0, y: 0, width: 98, height: 30)
        let highlight = DesktopHighlight(
            target: target,
            visible: target.insetBy(dx: -100, dy: -100),
            style: options.pointer,
            tint: options.tint,
            thickness: options.thickness,
            label: "Press"
        )
        Text("Preview")
            .font(.body.weight(.medium))
            .frame(width: target.width, height: target.height)
            .background(palette.badge.color, in: .rect(cornerRadius: KitRadius.small))
            .overlay {
                highlight.frame(width: highlight.frame.width, height: highlight.frame.height)
                    .offset(y: target.midY - highlight.frame.midY)
            }
            .padding(.top, 20)
            .frame(maxWidth: .infinity, minHeight: 88)
            .accessibilityLabel("Highlight preview")
    }
}
