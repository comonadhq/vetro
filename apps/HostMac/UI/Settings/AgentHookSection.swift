import SwiftUI

private let palette = KitPalette.standard

extension AgentHookProblem {
    var line: String {
        switch self {
        case .settingsNotReadable:
            "Vetro cannot read the settings file of Claude Code exactly, so it changed nothing."
        case .settingsNotWritten:
            "Vetro could not write the settings file of Claude Code."
        case .settingsChanged:
            "The settings file changed in the meantime. Set this up again."
        case .entryMissing:
            "The settings file of Claude Code does not name this copy of Vetro. Turn this off and set it up again."
        case .entryLeft:
            "Vetro could not take its entry out of the settings file. Repair the file, and then turn this off again."
        case .socketNotOpen:
            "Another copy of Vetro answers Claude Code, or this Mac refused the connection. Quit the other copy."
        case .appNotInstalled:
            "Move Vetro to the Applications folder first."
        }
    }
}

struct AgentHookSection: View {
    let controller: HostSessionController

    @State private var isChoosingFolder = false

    private var line: String {
        switch controller.agentHook.status {
        case .off:
            "Off. Claude Code asks for its permissions only on this Mac."
        case let .answers(file):
            "On, in \(file.abbreviatedPath). Your phone shows the complete command and its folder."
        case let .doesNotAnswer(file):
            "Set up in \(file.abbreviatedPath), but this copy of Vetro does not answer."
        case let .entryLeft(file):
            "Off, but the entry of Vetro is still in \(file.abbreviatedPath)."
        }
    }

    private var card: some View {
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "terminal.fill", tint: .gray),
                title: "Commands of Claude Code",
                subtitle: line
            ) {
                if controller.agentHook.status == .off {
                    Button("Set Up...") { controller.previewAgentHook() }
                        .buttonStyle(.kit(.prominent))
                } else {
                    Button("Turn Off") { controller.turnOffAgentHook() }
                        .buttonStyle(.kit())
                }
            }
            if let problem = controller.agentHook.problem {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
                    title: "Look at This",
                    subtitle: problem.line
                ) {
                    if case .doesNotAnswer = controller.agentHook.status {
                        Button("Try Again") { controller.startAgentHookIfOn() }
                            .buttonStyle(.kit())
                    } else if controller.agentHook.needsOtherFolder {
                        Button("Other Folder...") { isChoosingFolder = true }
                            .buttonStyle(.kit())
                    }
                }
                .agentFolderImporter(isPresented: $isChoosingFolder, controller: controller)
            }
            if controller.isAgentPaused {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "pause.fill", tint: .caution),
                    title: "Paused After 3 Refusals",
                    subtitle: "Claude Code asks only on this Mac for 10 minutes."
                ) {
                    Button("End Pause") { controller.endAgentPause() }
                        .buttonStyle(.kit())
                }
            }
        }
        .home(.agentCommands)
    }

    var body: some View {
        @Bindable var controller = controller
        KitSectionHeader(title: "Coding Agent")
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            card
        }
        KitFooter(
            text: "An approved command runs with all your rights on this Mac. "
                + "If your phone does not answer, Claude Code asks on this Mac or gets a no. "
                + "Vetro sends the command and its folder only to your phone, encrypted, and saves neither."
        )
        .sheet(isPresented: Binding(
            get: { controller.agentHook.change != nil },
            set: { isShown in
                if !isShown {
                    controller.agentHook.change = nil
                }
            }
        )) {
            if let change = controller.agentHook.change {
                AgentHookSheet(controller: controller, change: change)
                    .presentationPreventsAppTermination(false)
            }
        }
    }
}

struct AgentHookSheet: View {
    let controller: HostSessionController
    let change: AgentHookChange

    @State private var isChoosingFolder = false
    @State private var sendsAlerts: Bool

    init(controller: HostSessionController, change: AgentHookChange) {
        self.controller = controller
        self.change = change
        _sendsAlerts = State(initialValue: controller.alerts.isOn)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Let Claude Code Ask on Your Phone")
                .font(.headline)
            Text(
                "When Claude Code needs a permission for a command, it asks this helper of Vetro. "
                    + "Vetro changes only these lines in its settings file. Turn Off takes them out again."
            )
            .kitType(.detail)
            .foregroundStyle(palette.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)

            HStack(alignment: .firstTextBaseline) {
                Text(change.file.abbreviatedPath)
                    .kitType(.data)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Other Folder...") { isChoosingFolder = true }
                    .buttonStyle(.kit())
            }
            if !change.removedText.isEmpty, !change.isInTheFile {
                block(title: "Vetro takes out", text: change.removedText)
            }
            block(title: change.addedTitle, text: change.addedText)
            if let problem = controller.agentHook.problem {
                Text(problem.line)
                    .kitType(.note)
                    .foregroundStyle(palette.textDestructive.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if controller.alerts.services.sender.route == .ready {
                Toggle("Alert my phone when Vetro is closed there", isOn: $sendsAlerts)
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
            Text("Start a new session of Claude Code after this change.")
                .kitType(.note)
                .foregroundStyle(palette.textSecondary.color)
            HStack {
                Spacer()
                Button("Cancel") { controller.leaveAgentHookSetup() }
                    .buttonStyle(.kit())
                    .keyboardShortcut(.cancelAction)
                Button("Turn On") { controller.turnOnAgentHook(change, alertsPhone: sendsAlerts) }
                    .buttonStyle(.kit(.consent))
            }
        }
        .kitWindow(width: 520)
        .agentFolderImporter(isPresented: $isChoosingFolder, controller: controller)
    }

    private func block(title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .kitType(.note)
                .foregroundStyle(palette.textSecondary.color)
            ScrollView {
                Text(text)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(palette.textPrimary.color)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 180)
            .fixedSize(horizontal: false, vertical: true)
            .padding(10)
            .background(palette.card.color, in: .rect(cornerRadius: KitRadius.inner, style: .continuous))
        }
    }
}

private extension View {
    func agentFolderImporter(isPresented: Binding<Bool>, controller: HostSessionController) -> some View {
        fileImporter(isPresented: isPresented, allowedContentTypes: [.folder]) { result in
            if case let .success(folder) = result {
                controller.previewAgentHook(in: folder.appending(path: "settings.json"))
            }
        }
        .fileDialogBrowserOptions(.includeHiddenFiles)
        .fileDialogMessage("Choose the folder that holds the settings of Claude Code.")
    }
}

private extension AgentHookChange {
    var addedTitle: String {
        if isInTheFile {
            "This file already has the entry of Vetro"
        } else {
            before == nil ? "Vetro makes this file with" : "Vetro adds"
        }
    }
}

private extension URL {
    var abbreviatedPath: String {
        (path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath
    }
}
