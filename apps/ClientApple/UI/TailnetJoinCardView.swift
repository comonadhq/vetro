import SwiftUI
import TransportCore

struct TailnetJoinCardView: View {
    let store: WorkspaceStore
    let reach: TailnetReach
    let hostName: String
    let retryHost: PairedHostRecord?
    let onUpgrade: () -> Void

    var body: some View {
        TailnetStallScope(phase: reach) { isStalled, onRetry in
            if let card = TailnetJoinCard(reach: reach, hostName: hostName, isStalled: isStalled) {
                TailnetActionScope(
                    store: store,
                    retryHost: retryHost,
                    onUpgrade: onUpgrade,
                    onRetry: onRetry,
                    content: { perform in
                        TailnetJoinCardContent(card: card, onAction: perform)
                    }
                )
            }
        }
    }
}

struct TailnetStallScope<Phase: Equatable & Sendable, Content: View>: View {
    private struct StallKey: Equatable, Sendable {
        let phase: Phase
        let attempt: Int
    }

    let phase: Phase
    @ViewBuilder let content: (_ isStalled: Bool, _ onRetry: @escaping () -> Void) -> Content
    @State private var attempt = 0
    @State private var stalledKey: StallKey?

    var body: some View {
        let key = StallKey(phase: phase, attempt: attempt)
        content(stalledKey == key) { attempt &+= 1 }
            .task(id: key) {
                guard await (try? Task.sleep(for: .seconds(TailnetReachSummary.stallSeconds))) != nil else {
                    return
                }
                stalledKey = key
            }
    }
}

struct TailnetActionScope<Content: View>: View {
    let store: WorkspaceStore
    let retryHost: PairedHostRecord?
    let onUpgrade: () -> Void
    var onRetry: () -> Void = {}
    @ViewBuilder let content: (@escaping (TailnetJoinAction) -> Void) -> Content
    @Environment(\.openURL) private var openURL
    @State private var showingSignIn = false
    @State private var confirmingAccountSwitch = false

    var body: some View {
        content(perform)
            .sheet(isPresented: $showingSignIn) {
                TailnetSignInSheetView(store: store)
            }
            .confirmationDialog(
                "Use another account",
                isPresented: $confirmingAccountSwitch,
                titleVisibility: .visible
            ) {
                Button("Sign Out and Use Another Account", role: .destructive) {
                    Task {
                        await store.useAnotherTailnetAccount()
                        showingSignIn = true
                    }
                }
            } message: {
                Text(accountSwitchMessage)
            }
    }

    private var accountSwitchMessage: String {
        let names = store.tailnetHostsOnCurrentTailnet().map(\.hostName)
        guard !names.isEmpty else {
            return "This device signs out of its tailnet and starts a new sign-in."
        }
        return "These Macs lose their remote route until they join the new tailnet: "
            + names.joined(separator: ", ") + "."
    }

    private func perform(_ action: TailnetJoinAction) {
        switch action {
        case .upgrade:
            onUpgrade()
        case .turnOn:
            Task { await store.setRemoteAccessOn(true) }
        case .signIn, .continueSignIn:
            showingSignIn = true
        case .useAnotherAccount:
            confirmingAccountSwitch = true
        case .openAdminConsole:
            if let adminConsole = TailnetJoinAction.adminConsoleURL {
                openURL(adminConsole)
            }
        case .signInAgain:
            Task {
                if await store.resetTailnetState() {
                    showingSignIn = true
                }
            }
        case .retry:
            onRetry()
            Task { await store.retryTailnetReach(for: retryHost) }
        }
    }
}

struct TailnetJoinCardContent: View {
    let card: TailnetJoinCard
    let onAction: (TailnetJoinAction) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            glyph
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text(card.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(card.line)
                    .font(.footnote)
                    .foregroundStyle(card.tone == .success ? Color.green : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = card.action {
                    Button(action.title) {
                        onAction(action)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var glyph: some View {
        switch card.tone {
        case .offer:
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
        case .progress:
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.variableColor.iterative)
        case .blocked:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(.green)
        }
    }
}

struct PairingUpdateNoticeView: View {
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.subheadline.weight(.semibold))
                Text("This code comes from another Vetro version. Update both apps, then scan the new code.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}
