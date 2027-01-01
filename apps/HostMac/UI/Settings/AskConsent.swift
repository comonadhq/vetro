import SwiftUI

private let palette = KitPalette.standard

enum AskBeta {
    static let line = "Ask is in beta. It can choose the wrong control, so look at each step."
}

struct AskBetaTitle: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: text).kitType(.question).foregroundStyle(palette.textPrimary.color)
            KitBetaMark()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct AskFacts: View {
    struct Group: Identifiable {
        let title: String
        let facts: [String]

        var id: String { title }
    }

    static let groups = [
        Group(title: "What Vetro reads", facts: [
            "When you ask here or on your phone, this Mac reads the names of buttons, links, tabs, switches and fields "
                + "in the front window, and the text of an open question.",
            "To read the text of a document or a picture of a window, Vetro asks you each time. It skips password "
                + "fields.",
            "Ask never works in System Settings, and in the terminals and password apps that Vetro knows."
        ]),
        Group(title: "What stays on this Mac", facts: [
            "Exact names work offline. A model that you choose compares your words with names on this Mac.",
            "This Mac remembers your last 12 requests for up to 5 quiet minutes, so you can say “put it on the right”. "
                + "A lock or a closed bar removes them.",
            "A phone sees matches for its own request. A connected assistant sees only what you choose to share."
        ]),
        Group(title: "What you decide", facts: [
            "You can ask to open apps, move windows and sort files. You choose the folder and check the names before "
                + "Vetro moves files. It skips folders inside.",
            "Vetro does only steps that it knows, such as a tab, a menu, a switch or Next Page. For each other button, "
                + "it shows the place and you click it.",
            "The name of a button can hide what it does. Look at each step before you say yes."
        ])
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Self.groups) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: group.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.textPrimary.color)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.facts, id: \.self) { fact in
                        Text(verbatim: fact)
                            .kitType(.detail)
                            .foregroundStyle(palette.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

struct DesktopTurnOnCard: View {
    let mac: HostSessionController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                AskBetaTitle(text: "Talk to your Mac")
                Text("Say what you want, and Vetro finds the step. \(mac.ask.services.preferences.approval.promise)")
                    .foregroundStyle(palette.textSecondary.color)
                Text(AskBeta.line).foregroundStyle(palette.textSecondary.color)
            }
            AskFacts()
        }
    }
}

struct DesktopTurnOnButtons: View {
    let mac: HostSessionController

    var body: some View {
        HStack(spacing: 10) {
            Label("Your speech stays on this Mac", systemImage: "lock.fill")
                .font(.callout)
                .foregroundStyle(palette.textSecondary.color)
            Spacer()
            Button("Not Now") { mac.ask.services.panel.close() }
                .buttonStyle(.kit())
                .keyboardShortcut(.cancelAction)
            Button("Turn On and Talk") { Task { await mac.ask.services.desktop.turnOnAndTalk(on: mac) } }
                .buttonStyle(.kit(.consent))
                .accessibilityIdentifier("ask.turnOnAndTalk")
        }
    }
}

struct AskConsentSheet: View {
    let controller: HostSessionController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if controller.ask.isOn {
            AskSetupGuide(mac: controller)
        } else {
            consent
        }
    }

    private var promise: String { controller.ask.services.preferences.approval.promise }

    private var consent: some View {
        VStack(alignment: .leading, spacing: 16) {
            AskBetaTitle(text: "Let Vetro Read the Screen for Ask?")
            Text("Say or type what you want, and Vetro finds the step. \(promise)")
                .foregroundStyle(palette.textSecondary.color)
            Text(AskBeta.line).foregroundStyle(palette.textSecondary.color)
            AskFacts()
            HStack {
                Spacer()
                Button("Not Now") { dismiss() }
                    .buttonStyle(.kit())
                    .keyboardShortcut(.cancelAction)
                Button("Turn On") {
                    Task { await controller.ask.services.desktop.turnOn(on: controller) }
                }
                .buttonStyle(.kit(.consent))
                .accessibilityIdentifier("ask.turnOn")
            }
        }
        .kitWindow(width: 560)
    }
}

struct AskSetupGuide: View {
    let mac: HostSessionController
    @Environment(\.dismiss) private var dismiss

    private var options: DesktopPreferences { mac.ask.services.preferences }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Ask is on").kitType(.question).accessibilityAddTraits(.isHeader)
                Text("Exact names need no model. You can add one in Settings, Ask, Advanced.")
                    .foregroundStyle(palette.textSecondary.color)
            }
            KitPlate {
                accessStep
                speechStep
                keyStep
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.kit()).keyboardShortcut(.cancelAction)
                Button("Talk to Vetro") {
                    dismiss()
                    mac.ask.services.panel.show(mac)
                    Task { await mac.ask.services.desktop.talkNow(on: mac) }
                }
                .buttonStyle(.kit(.prominent))
                .disabled(mac.activeSessionID != nil)
                .accessibilityIdentifier("ask.talk")
            }
        }
        .kitWindow(width: 560)
        .task {
            await options.speech.language.checkOnce(options.locale)
            repeat { await mac.lookAtPermissions(alsoInANewStart: true) }
            while await (try? Task.sleep(for: .seconds(1))) != nil
        }
    }

    private var accessStep: some View {
        let isAllowed = mac.accessibilityPermission == .allowed
        return KitStepRow(
            1,
            of: 3,
            title: Text("Accessibility"),
            detail: Text("Vetro finds buttons and does your steps."),
            state: isAllowed ? .done : .now
        ) {
            if !isAllowed {
                Button(mac.permissionStep(.accessibility).title) { mac.openSystemSettings(for: .accessibility) }
                    .buttonStyle(.kit(.prominent))
            }
        }
    }

    private var speechStep: some View {
        let status = options.speech.language.status
        let isReady = options.speech.selected == .whisper || status.isReady
        return KitStepRow(
            2,
            of: 3,
            title: Text("Speech"),
            detail: Text(verbatim: status.guideLine),
            state: isReady ? .done : .now
        ) {
            if !isReady { DesktopLanguageAction(mac: mac) }
        }
    }

    private var keyStep: some View {
        KitStepRow(
            3,
            of: 3,
            title: Text("A key to talk, if you like"),
            detail: Text(verbatim: mac.ask.services.shortcut.offer),
            state: mac.ask.services.shortcut.needsChoice ? .next : .done
        ) {
            DesktopKeyButton(mac: mac)
        }
    }
}

private extension DesktopLanguageSetup.Status {
    var isReady: Bool { if case .ready = self { true } else { false } }

    var guideLine: String {
        switch self {
        case .checking: "Checking the speech file…"
        case .unavailable: "Apple Speech doesn’t know this language. Choose another one in Microphone and Language."
        case let .ready(name): "\(DictationLanguages.title(of: name)) is ready. Your speech stays on this Mac."
        case let .downloading(name, percent): "Getting \(DictationLanguages.title(of: name)) from Apple… \(percent)%"
        case let .missing(name): "\(DictationLanguages.title(of: name)) needs a file from Apple."
        case let .failed(name): "\(DictationLanguages.title(of: name)) didn’t arrive. Check the network."
        }
    }
}

struct DesktopLanguageAction: View {
    let mac: HostSessionController

    private var setup: DesktopLanguageSetup { mac.ask.services.preferences.speech.language }

    var body: some View {
        switch setup.status {
        case .checking, .ready, .unavailable: EmptyView()
        case let .downloading(_, percent):
            ProgressView(value: Double(percent), total: 100).frame(width: 72)
            Button("Cancel") { setup.cancel() }.buttonStyle(.kit())
        case .missing: Button("Download") { setup.download() }.buttonStyle(.kit(.prominent))
        case .failed: Button("Try Again") { setup.download() }.buttonStyle(.kit(.prominent))
        }
    }
}

struct DesktopKeyOffer: View {
    let mac: HostSessionController

    var body: some View {
        HStack(spacing: 12) {
            Text(verbatim: mac.ask.services.shortcut.offer)
                .font(.callout)
                .foregroundStyle(palette.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            DesktopKeyButton(mac: mac)
        }
        .padding(12)
        .background(palette.badge.color.opacity(0.55), in: .rect(cornerRadius: KitRadius.outer))
    }
}

struct DesktopKeyButton: View {
    let mac: HostSessionController

    private var shortcut: DesktopShortcut { mac.ask.services.shortcut }

    var body: some View {
        if shortcut.unavailable {
            Button("Use \(shortcut.otherKey.title)") { shortcut.select(shortcut.otherKey, on: mac) }
                .buttonStyle(.kit())
                .accessibilityLabel(shortcut.otherKey == .space ? "Use Control Shift Space" : "Use Control Shift V")
            Button("Turn Off") { shortcut.select(.off, on: mac) }.buttonStyle(.kit())
        } else if shortcut.selection == .off {
            Button("Use ⌃⇧Space") { shortcut.select(.space, on: mac) }
                .buttonStyle(.kit())
                .accessibilityLabel("Use Control Shift Space")
                .accessibilityIdentifier("ask.useKey")
        } else {
            Text(verbatim: shortcut.selection.title).foregroundStyle(palette.textSecondary.color)
            Button("Turn Off") { shortcut.select(.off, on: mac) }.buttonStyle(.kit())
        }
    }
}
