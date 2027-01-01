import AppKit
import SwiftUI

private let palette = KitPalette.standard

struct AskAdvancedSheet: View {
    enum Page: String, CaseIterable, Identifiable {
        case understanding, voice, highlight, tools, skills, history

        var id: Self { self }

        var title: String {
            switch self {
            case .understanding: "Understanding"
            case .voice: "Voice"
            case .highlight: "Highlight"
            case .tools: "Local Tools"
            case .skills: "Skills"
            case .history: "History"
            }
        }
    }

    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @State var page = Page.understanding

    var body: some View {
        AskSheet(
            title: HostFunction.askAdvanced.title,
            width: 640,
            height: max(420, min(720, (NSScreen.main?.visibleFrame.height ?? 820) - 100))
        ) {
            Picker("Settings", selection: $page) {
                ForEach(Page.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            KitPage { AskAdvancedPage(page: page, mac: mac, options: options) }
                .padding([.horizontal, .bottom], -KitMetrics.pageInset)
                .padding(.top, -8)
        }
    }
}

struct AskAdvancedPage: View {
    let page: AskAdvancedSheet.Page
    let mac: HostSessionController
    let options: DesktopPreferences

    var body: some View {
        switch page {
        case .understanding: AskUnderstandingPage(mac: mac, options: options)
        case .voice: AskVoicePage(mac: mac, options: options)
        case .highlight: AskHighlightPage(options: options)
        case .tools: AskToolsPage(mac: mac)
        case .skills: DesktopSkillRows(mac: mac, skills: mac.ask.services.skills)
        case .history: AskHistoryPage(activity: options.activity)
        }
    }
}

struct AskUnderstandingPage: View {
    let mac: HostSessionController
    @Bindable var options: DesktopPreferences
    @State private var showsGuide = false

    private var assistant: AskAssistant { mac.ask.services.assistant }

    var body: some View {
        KitSectionHeader(title: "Words")
        KitCard {
            provider
            DesktopModelRow(mac: mac)
            if mac.ask.isOn, assistant.hasDownload, assistant.progress == nil {
                DesktopModelUpdateRow(updates: assistant.updates)
            }
        }
        KitFooter(text: "Exact names always come first, and they work offline. A model helps with other words.")
        KitSectionHeader(title: "Pictures")
        KitCard {
            DesktopVisionRow(mac: mac)
            AskSwitchRow(
                title: "Read Button Labels in the Picture",
                line: "Reads the picture of unnamed buttons on this Mac. Vetro only points to them.",
                isOn: Binding(get: { assistant.readsButtons }, set: { mac.readAskButtonLabels($0) })
            )
            .disabled(!mac.ask.isOn)
        }
        KitSectionHeader(title: "Steps")
        KitCard { steps }.disabled(!mac.ask.isOn)
        KitCard {
            KitRow(title: "Setup Guide", subtitle: "Checks access, the speech file and the key to talk.") {
                Button("Show Guide") { showsGuide = true }.buttonStyle(.kit()).disabled(!mac.ask.isOn)
            }
        }
        .sheet(isPresented: $showsGuide) {
            AskConsentSheet(controller: mac).presentationPreventsAppTermination(false)
        }
    }

    private var provider: some View {
        KitRow(
            glyph: KitRowGlyph(systemImage: "scope", tint: .blue),
            title: "Understanding",
            subtitle: assistant.availability
        ) {
            Picker("Understanding", selection: Binding(
                get: { assistant.provider },
                set: { mac.chooseAskProvider($0) }
            )) {
                ForEach(AskProvider.allCases, id: \.self) { provider in
                    Text(provider.title).tag(provider)
                        .disabled(provider == .downloaded && !assistant.hasDownload)
                }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize().disabled(!mac.ask.isOn)
        }
    }

    @ViewBuilder private var steps: some View {
        AskSwitchRow(
            title: DesktopPreferences.onlyPointTitle,
            line: "Vetro shows where a control is, and you click it.",
            isOn: Binding(get: { assistant.showOnly }, set: { mac.showAskTargetsOnly($0) })
        )
        AskSwitchRow(
            title: "Offer a Review for More Buttons",
            line: "For a named button in an app, choose Review Press and check its effect. Web pages, dialogs and "
                + "protected actions stay with you.",
            isOn: Binding(get: { options.advanced }, set: {
                options.advanced = $0
                mac.interruptAsk(.stopped)
            })
        )
        AskSwitchRow(
            title: "Look for the Next Step",
            line: "After a change that Vetro could check, it looks for your next step in the same window.",
            isOn: $options.continuePlan
        )
        KitRow(title: "After 30 Quiet Seconds") {
            Picker("After 30 Quiet Seconds", selection: $options.idleBar) {
                Text("Keep Bar Open").tag(DesktopPreferences.IdleBar.open)
                Text("Fold to Icon").tag(DesktopPreferences.IdleBar.fold)
                Text("Hide").tag(DesktopPreferences.IdleBar.hide)
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
        }
    }
}

struct AskSwitchRow: View {
    let title: String
    let line: String
    @Binding var isOn: Bool

    var body: some View {
        KitRow(title: title, subtitle: line) {
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
        }
    }
}

struct AskCheckbox: View {
    let title: String
    let line: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(line)
                    .font(.callout)
                    .foregroundStyle(palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityLabel(title)
        .accessibilityHint(line)
    }
}

struct AskHighlightPage: View {
    @Bindable var options: DesktopPreferences

    var body: some View {
        KitSectionHeader(title: "Highlight")
        KitCard {
            DesktopPointerSample(options: options).kitRowInset()
            KitRow(title: "Style") {
                Picker("Style", selection: $options.pointer) {
                    ForEach(DesktopPreferences.Pointer.allCases, id: \.self) { style in
                        Text(verbatim: style.rawValue.capitalized).tag(style)
                    }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            KitRow(title: "Color") {
                Picker("Color", selection: $options.tint) {
                    ForEach(DesktopPreferences.Tint.allCases, id: \.self) { tint in
                        Text(verbatim: tint.rawValue.capitalized).tag(tint)
                    }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            AskSwitchRow(
                title: "Glide Between Controls",
                line: "The highlight slides from one control to the next.",
                isOn: $options.glide
            )
        }
        KitSectionHeader(title: "Pointer")
        KitCard {
            AskSwitchRow(
                title: "Use the Pointer With the Shortcut",
                line: "Point to a control, press the shortcut and ask “What is this?” or “Click this”.",
                isOn: $options.pointing
            )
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

struct AskToolsPage: View {
    let mac: HostSessionController

    private var link: DesktopLink { mac.ask.services.link }

    var body: some View {
        KitSectionHeader(title: "Local MCP Apps")
        KitCard {
            if let front = link.front {
                KitRow(title: front.app.name, subtitle: link.accessSummary) {
                    Button("Disconnect") { link.disconnect() }.buttonStyle(.kit())
                }
            }
            DesktopClientView(link: link, setup: DesktopToolSetup(bundle: Bundle.main.bundlePath)).kitRowInset()
        }
        KitFooter(text: "Start a connection from the Ask bar. Each request needs your review.")
    }
}

struct AskHistoryPage: View {
    let activity: DesktopActivity
    @State private var confirmClear = false

    var body: some View {
        KitSectionHeader(title: "Activity on This Mac")
        KitCard {
            KitRow(
                title: "Keep Local Activity",
                subtitle: "Up to 100 action types, times and results. Off clears the list."
            ) {
                Picker("Keep Local Activity", selection: Binding(get: { activity.days }, set: activity.retain)) {
                    Text("Off").tag(0)
                    Text("1 Day").tag(1)
                    Text("7 Days").tag(7)
                    Text("30 Days").tag(30)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            if activity.days > 0 {
                KitRow(title: activity.items.isEmpty ? "No Recent Actions" : "Recent Actions") {
                    Button("Clear…") { confirmClear = true }.buttonStyle(.kit()).disabled(activity.items.isEmpty)
                }
                ForEach(activity.items) { item in
                    KitRow(
                        title: item.kind.rawValue,
                        subtitle: item.date.formatted(date: .abbreviated, time: .shortened)
                    ) {
                        Text(verbatim: item.result.rawValue).foregroundStyle(palette.textSecondary.color)
                    }
                }
            }
        }
        .onAppear { activity.prune() }
        .confirmationDialog("Clear activity on this Mac?", isPresented: $confirmClear) {
            Button("Clear Activity", role: .destructive) { activity.clear() }
        }
    }
}
