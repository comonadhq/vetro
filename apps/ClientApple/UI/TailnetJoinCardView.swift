import SwiftUI
import TransportCore

struct TailnetJoinCardView: View {
    private struct StallKey: Equatable {
        let reach: TailnetReach
        let attempt: Int
    }

    let store: WorkspaceStore
    let reach: TailnetReach
    let hostName: String
    let retryHost: PairedHostRecord?
    let onUpgrade: () -> Void
    @State private var attempt = 0
    @State private var stalledKey: StallKey?

    private var stallKey: StallKey {
        StallKey(reach: reach, attempt: attempt)
    }

    var body: some View {
        if let card = TailnetJoinCard(reach: reach, hostName: hostName, isStalled: stalledKey == stallKey) {
            TailnetActionScope(
                store: store,
                retryHost: retryHost,
                onUpgrade: onUpgrade,
                onRetry: { attempt &+= 1 },
                content: { perform in
                    TailnetJoinCardContent(card: card, onAction: perform)
                }
            )
            .task(id: stallKey) {
                let waited = stallKey
                guard await (try? Task.sleep(for: .seconds(TailnetJoinCard.stallSeconds))) != nil else {
                    return
                }
                stalledKey = waited
            }
        }
    }
}

struct TailnetActionScope<Content: View>: View {
    let store: WorkspaceStore
    let retryHost: PairedHostRecord?
    let onUpgrade: () -> Void
    var onRetry: () -> Void = {}
    @ViewBuilder let content: (@escaping (TailnetJoinAction) -> Void) -> Content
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
