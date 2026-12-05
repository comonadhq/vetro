import NetworkAdapters
import SwiftUI
import TransportCore

struct RemoteSetupStatusCard: View {
    let controller: HostSessionController

    private var nodeState: TailnetNodeState {
        controller.remoteSetup.nodeState
    }

    var body: some View {
        let step = controller.isTailnetAvailable
            ? controller.remoteSetupStep
            : RemoteSetupStep(line: "Remote access is not available on this Mac.", action: nil, showsProgress: false)
        let actions = controller.isTailnetAvailable ? controller.remoteSetupActions : []
        let glyph = statusGlyph
        let confirmation = controller.remoteSetup.signOutConfirmation
        return RemoteSetupCard(
            header: "Your Tailnet",
            footer: controller.remoteSetup.signOutFailure.map(tailnetSignOutFailureLine)
        ) {
            RemoteSetupRowView(
                systemImage: glyph.name,
                glyphStyle: glyph.color,
                title: "Tailscale",
                subtitle: step.line
            ) {
                HStack(spacing: 10) {
                    if step.showsProgress {
                        ProgressView()
                            .controlSize(.small)
                    }
                    if confirmation == nil {
                        ForEach(actions, id: \.self) { action in
                            remoteSetupActionButton(action)
                        }
                    }
                }
            }
            if let confirmation {
                Divider()
                signOutConfirmationView(confirmation)
            }
            if let node = nodeState.runningNode {
                if let hint = controller.remoteSetupExpiryHint {
                    Divider()
                    RemoteSetupRowView(
                        systemImage: "clock.badge.exclamationmark",
                        glyphStyle: .orange,
                        title: hint.title,
                        subtitle: "To keep remote access, turn off key expiry for this Mac in the admin console."
                    ) {
                        Button("Open Admin Console") {
                            Task { await controller.performRemoteSetupAction(.openAdminConsole) }
                        }
                    }
                }
                Divider()
                TailnetNodeNameRow(
                    current: controller.tailnetNodeNameForRename ?? node.nodeName,
                    rename: { name in await controller.renameTailnetNode(to: name) }
                )
            }
        }
    }

    @ViewBuilder
    private func remoteSetupActionButton(_ action: RemoteSetupAction) -> some View {
        let button = Button(action.title) {
            Task { await controller.performRemoteSetupAction(action) }
        }
        switch action {
        case .signOut:
            button.buttonStyle(.bordered)
        case .cancel:
            button.buttonStyle(.borderedProminent).tint(.gray)
        case .startHosting, .signIn, .renew, .signInAgain, .openAdminConsole, .retry:
            button.buttonStyle(.borderedProminent).tint(.accentColor)
        }
    }

    private func signOutConfirmationView(_ confirmation: TailnetSignOutConfirmation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign out of your tailnet?")
                    .font(.body.weight(.medium))
                Text(confirmation.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") {
                    controller.cancelTailnetSignOut()
                }
                .keyboardShortcut(.cancelAction)
                Button("Sign Out", role: .destructive) {
                    Task { await controller.confirmTailnetSignOut() }
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
        .padding(.leading, 40)
        .padding(.vertical, 12)
    }

    private var statusGlyph: (name: String, color: Color) {
        switch nodeState {
        case .running:
            ("checkmark.circle.fill", .green)
        case .starting, .awaitingLogin:
            ("arrow.triangle.2.circlepath", .accentColor)
        case .awaitingApproval:
            ("hourglass", .orange)
        case .failed:
            ("exclamationmark.triangle.fill", .orange)
        case .signedOut(.keyExpired):
            ("clock.badge.exclamationmark", .orange)
        case .stopped, .signedOut(.notSignedIn):
            ("person.crop.circle", .secondary)
        }
    }
}

private struct TailnetNodeNameRow: View {
    let current: TailnetNodeName
    let rename: @MainActor (TailnetNodeName) async -> Void

    @State private var draft: String

    init(current: TailnetNodeName, rename: @escaping @MainActor (TailnetNodeName) async -> Void) {
        self.current = current
        self.rename = rename
        _draft = State(initialValue: current.rawValue)
    }

    var body: some View {
        let parsed = parseTailnetNodeNameDraft(draft, current: current)
        VStack(alignment: .leading, spacing: 0) {
            RemoteSetupRowView(
                systemImage: "character.cursor.ibeam",
                title: "Device name",
                subtitle: "Sets the tailnet address of this Mac."
            ) {
                HStack(spacing: 8) {
                    TextField("Device name", text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .labelsHidden()
                        .frame(width: 170)
                        .onSubmit { submit(parsed) }
                    Button("Rename") {
                        submit(parsed)
                    }
                    .fixedSize()
                    .disabled(parsed.validName == nil)
                }
                .layoutPriority(1)
            }
            if parsed == .invalid {
                Text("Use lowercase letters, digits and hyphens, at most 63, and end with -vetro.")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .padding(.leading, 40)
                    .padding(.bottom, 10)
            }
        }
        .onChange(of: current) { _, saved in draft = saved.rawValue }
    }

    private func submit(_ parsed: TailnetNodeNameDraft) {
        guard let name = parsed.validName else {
            return
        }
        Task { await rename(name) }
    }
}

private extension TailnetNodeNameDraft {
    var validName: TailnetNodeName? {
        guard case let .valid(name) = self else {
            return nil
        }
        return name
    }
}
