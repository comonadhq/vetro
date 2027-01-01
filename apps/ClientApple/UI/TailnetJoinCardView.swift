import SwiftUI
import TransportCore

struct TailnetJoinCardView: View {
    let store: WorkspaceStore
    let reach: TailnetReach
    let hostName: String
    let retryHost: PairedHostRecord?
    var onOpenSignIn: ((TailnetSignInSheet) -> Void)?
    var isAsking: Binding<Bool> = .constant(false)

    var body: some View {
        TailnetStallScope(phase: reach) { isStalled, onRetry in
            if let card = TailnetJoinCard(reach: reach, hostName: hostName, isStalled: isStalled) {
                TailnetActionScope(
                    store: store,
                    retryHost: retryHost,
                    onRetry: onRetry,
                    onOpenSignIn: onOpenSignIn,
                    isAsking: isAsking,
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
    var onRetry: () -> Void = {}
    var onOpenSignIn: ((TailnetSignInSheet) -> Void)?
    var isAsking: Binding<Bool> = .constant(false)
    @ViewBuilder let content: (@escaping (TailnetJoinAction) -> Void) -> Content
    @Environment(\.openURL) private var openURL
    @State private var showingSignIn = false
    @State private var isRenewing = false
    @State private var confirmation: TailnetAccountChangeConfirmation?

    var body: some View {
        content(perform)
            .sheet(
                isPresented: Binding(
                    get: { !store.faceIDLockController.shouldBlockVideoFrames && showingSignIn },
                    set: { isPresented in
                        if !isPresented {
                            showingSignIn = false
                        }
                    }
                )
            ) {
                TailnetSignInSheetView(store: store, mac: retryHost, isRenewing: isRenewing)
            }
            .confirmationDialog(
                confirmation?.title ?? LocalizedStringResource(""),
                isPresented: Binding(
                    get: { !store.faceIDLockController.shouldBlockVideoFrames && confirmation != nil },
                    set: { isPresented in
                        if !isPresented {
                            confirmation = nil
                        }
                    }
                ),
                titleVisibility: .visible,
                presenting: confirmation
            ) { confirmation in
                Button(confirmation.confirmTitle, role: .destructive) {
                    confirm(confirmation.change)
                }
            } message: { confirmation in
                Text(confirmation.message)
            }
            .onChange(of: confirmation != nil) { isAsking.wrappedValue = confirmation != nil }
            .onDisappear { isAsking.wrappedValue = false }
            .onChange(of: store.faceIDLockController.shouldBlockVideoFrames) { _, isBlocked in
                if isBlocked {
                    showingSignIn = false
                    confirmation = nil
                }
            }
    }

    private func confirm(_ change: TailnetAccountChange) {
        switch change {
        case .signOut:
            Task { await store.signOutOfTailnet() }
        case .useAnotherAccount:
            Task {
                await store.useAnotherTailnetAccount()
                showSignIn(renewing: false)
            }
        }
    }

    private func showSignIn(renewing: Bool) {
        if let onOpenSignIn {
            onOpenSignIn(renewing ? .renew : .signIn(mac: retryHost?.publicKeyHex))
            return
        }
        isRenewing = renewing
        showingSignIn = true
    }

    private func perform(_ action: TailnetJoinAction) {
        switch action {
        case .turnOn:
            Task { await store.setRemoteAccessOn(true) }
        case .signIn, .continueSignIn:
            showSignIn(renewing: false)
        case .useAnotherAccount:
            confirmation = store.tailnetAccountChangeConfirmation(.useAnotherAccount)
        case .signOut:
            confirmation = store.tailnetAccountChangeConfirmation(.signOut)
        case .openAdminConsole:
            if let adminConsole = TailnetJoinAction.adminConsoleURL {
                openURL(adminConsole)
            }
        case .signInAgain:
            Task {
                if await store.resetTailnetState() {
                    showSignIn(renewing: false)
                }
            }
        case .renew:
            showSignIn(renewing: true)
            Task { await store.renewTailnetSignIn() }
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
        KitCard {
            KitRow(
                glyph: glyph,
                title: card.title,
                verbatimSubtitle: String(localized: card.line)
            ) {
                trailingIndicator
            }
            .accessibilityElement(children: .combine)
            if let action = card.action {
                KitActionRow(title: action.title) {
                    onAction(action)
                }
            }
        }
    }

    private var glyph: KitRowGlyph {
        switch card.tone {
        case .offer:
            KitRowGlyph(systemImage: "point.3.connected.trianglepath.dotted", tint: .blue)
        case .progress:
            KitRowGlyph(systemImage: "dot.radiowaves.left.and.right", tint: .blue)
        case .blocked:
            KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution)
        case .success:
            KitRowGlyph(systemImage: "point.3.connected.trianglepath.dotted", tint: .green)
        }
    }

    @ViewBuilder
    private var trailingIndicator: some View {
        switch card.tone {
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.title3)
                .foregroundStyle(KitTint.green.color)
                .accessibilityHidden(true)
        case .progress where card.action == nil:
            ProgressView()
        case .offer, .progress, .blocked:
            EmptyView()
        }
    }
}

struct PairingUpdateNoticeView: View {
    let message: LocalizedStringResource

    var body: some View {
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: "arrow.down.circle.fill", tint: .blue),
                title: message,
                subtitle: "This code comes from another Vetro version. Update both apps, then scan the new code."
            )
        }
    }
}
