import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct TailnetGroup: View {
    let controller: HostSessionController

    private var nodeState: TailnetNodeState {
        controller.remoteSetup.nodeState
    }

    var body: some View {
        let step = controller.isTailnetAvailable
            ? controller.remoteSetupStep
            : RemoteSetupStep(
                line: controller.shownDevices == .savedByANewerVersion
                    ? HostErrorNotice.savedByANewerVersion.message
                    : "Tailscale cannot start on this Mac. Quit Vetro, then open it again.",
                action: nil,
                showsProgress: false
            )
        let actions = controller.isTailnetAvailable
            ? controller.remoteSetupActions.filter { $0 != .startHosting }
            : []
        let confirmation = controller.remoteSetup.signOutConfirmation
        KitSectionHeader(title: "Tailscale")
        KitCard {
            KitRow(glyph: statusGlyph, title: HostFunction.tailscaleAccount.title, subtitle: step.line) {
                HStack(spacing: 8) {
                    if step.showsProgress {
                        ProgressView()
                            .controlSize(.small)
                    }
                    if confirmation == nil {
                        ForEach(actions, id: \.self) { action in
                            actionButton(action)
                        }
                    }
                }
            }
            .home(.tailscaleAccount)
            if let confirmation {
                signOutConfirmationRow(confirmation)
            }
            if nodeState.runningNode != nil {
                if let hint = controller.remoteSetupExpiryHint {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .orange),
                        title: hint.title,
                        subtitle: "To keep remote access, turn off key expiry for this Mac in the admin console."
                    ) {
                        Button(RemoteSetupAction.openAdminConsole.title) {
                            Task { await controller.performRemoteSetupAction(.openAdminConsole) }
                        }
                        .buttonStyle(.kit())
                    }
                }
            }
            Group {
                if let node = nodeState.runningNode {
                    TailnetNodeNameRow(
                        current: controller.tailnetNodeNameForRename ?? node.nodeName,
                        rename: { name in await controller.renameTailnetNode(to: name) }
                    )
                } else {
                    KitRow(title: HostFunction.macName.title, subtitle: controller.remoteSetupNextStep)
                }
            }
            .home(.macName)
        }
        if !controller.canSetUpRemoteAccess, !controller.tailnetSettings.hasStoredSignIn {
            KitFooter(text: "Start sharing first, then sign in to Tailscale.")
        }
        if let failure = controller.remoteSetup.signOutFailure {
            KitFooter(text: tailnetSignOutFailureLine(failure))
        }
    }

    private func actionButton(_ action: RemoteSetupAction) -> some View {
        let role: KitButtonRole = switch action {
        case .signOut, .cancel: .standard
        case .startHosting, .signIn, .renew, .signInAgain, .openAdminConsole, .retry: .prominent
        }
        return Button(action.title) {
            Task { await controller.performRemoteSetupAction(action) }
        }
        .buttonStyle(.kit(role))
        .disabled(role == .prominent && action != .openAdminConsole && !controller.canSetUpRemoteAccess)
    }

    private func signOutConfirmationRow(_ confirmation: TailnetSignOutConfirmation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign out of Tailscale?")
                    .font(.body.weight(.medium))
                    .foregroundStyle(palette.textPrimary.color)
                Text(confirmation.message)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    controller.cancelTailnetSignOut()
                }
                .buttonStyle(.kit())
                .keyboardShortcut(.cancelAction)
                Button("Sign Out", role: .destructive) {
                    Task { await controller.confirmTailnetSignOut() }
                }
                .buttonStyle(.kit(.destructive))
            }
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
    }

    private var statusGlyph: KitRowGlyph {
        switch nodeState {
        case .running:
            KitRowGlyph(systemImage: "checkmark", tint: .green)
        case .starting, .awaitingLogin:
            KitRowGlyph(systemImage: "arrow.triangle.2.circlepath", tint: .blue)
        case .awaitingApproval:
            KitRowGlyph(systemImage: "hourglass", tint: .orange)
        case .failed:
            KitRowGlyph(systemImage: "exclamationmark.triangle", tint: .orange)
        case .signedOut(.keyExpired):
            KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .orange)
        case .stopped, .signedOut(.notSignedIn):
            KitRowGlyph(systemImage: "point.3.connected.trianglepath.dotted", tint: .gray)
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
            KitRow(title: HostFunction.macName.title, subtitle: HostFunction.macName.sentence) {
                HStack(spacing: 8) {
                    TextField(HostFunction.macName.title, text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .labelsHidden()
                        .frame(width: 220)
                        .onSubmit { submit(parsed) }
                    Button("Rename") {
                        submit(parsed)
                    }
                    .buttonStyle(.kit())
                    .disabled(parsed.validName == nil)
                }
            }
            if parsed == .invalid {
                Text("Use lowercase letters, digits and hyphens, at most 63, and end with -vetro.")
                    .font(.subheadline)
                    .foregroundStyle(palette.textDestructive.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, KitMetrics.rowInset)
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
