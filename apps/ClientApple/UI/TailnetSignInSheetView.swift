import SafariServices
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

enum TailnetSignInPage: Equatable, Sendable {
    case signingIn
    case checking
    case solve(TailnetReach)
    case macIsMissing
    case done

    init(node: TailnetNodeState, reach: TailnetReach?, hasCloudflare: Bool = false) {
        switch node {
        case .stopped, .starting, .signedOut, .awaitingLogin, .failed:
            self = .signingIn
        case .awaitingApproval:
            self = .solve(.awaitingApproval)
        case .running:
            self = switch reach {
            case nil, .ready, .connected: .done
            case .lanOnly: hasCloudflare ? .done : .macIsMissing
            case .findingRoute, .contactingTailscale: .checking
            case let reach?: .solve(reach)
            }
        }
    }
}

struct TailnetSignInSheetView: View {
    private struct StallKey: Equatable {
        let state: TailnetNodeState
        let attempt: Int
    }

    let store: WorkspaceStore
    let mac: PairedHostRecord?
    let isRenewing: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var closedSignInURL: URL?
    @State private var signInHereURL: URL?
    @State private var attempt = 0
    @State private var stalledKey: StallKey?
    @State private var hasSucceeded = false

    init(store: WorkspaceStore, mac: PairedHostRecord? = nil, isRenewing: Bool = false) {
        self.store = store
        self.mac = mac
        self.isRenewing = isRenewing
    }

    private var stallKey: StallKey {
        StallKey(state: store.signInSheetNodeState, attempt: attempt)
    }

    private var awaitingSignInURL: URL? {
        guard case let .awaitingLogin(url, _) = store.signInSheetNodeState else {
            return nil
        }
        return url
    }

    private var browserPrompt: SafariSignInPrompt? {
        guard let url = awaitingSignInURL, url != closedSignInURL,
              store.signInApprovalOffer == nil || signInHereURL == url
        else {
            return nil
        }
        return SafariSignInPrompt(url: url)
    }

    private var page: TailnetSignInPage {
        guard !hasSucceeded else {
            return .done
        }
        let current = mac.flatMap { mac in store.pairedHosts.first { $0.publicKeyHex == mac.publicKeyHex } }
        return TailnetSignInPage(
            node: store.signInSheetNodeState,
            reach: current.map { store.tailnetReach(for: $0) },
            hasCloudflare: current?.cloudflareNamedRoute != nil
        )
    }

    var body: some View {
        KitSheet(
            title: mac.map { "Use \($0.hostName) from anywhere" } ?? "Tailscale",
            onClose: { dismiss() },
            content: {
                KitScrollPage {
                    WayPicture(way: .tailscale, isReady: page == .done)
                        .frame(maxWidth: 260)
                        .frame(maxWidth: .infinity)
                    content
                    KitFooter(text: """
                    This device joins as \(nodeName). Tailscale carries the data, but it cannot read it. \
                    Vetro is not made by Tailscale.
                    """)
                }
            }
        )
        .sheet(item: signInPrompt) { prompt in
            SafariSignInView(prompt: prompt)
                .ignoresSafeArea()
        }
        .task {
            if !isRenewing, page == .signingIn, awaitingSignInURL == nil {
                start()
            }
        }
        .task(id: stallKey) {
            let waited = stallKey
            guard await (try? Task.sleep(for: .seconds(TailnetReachSummary.stallSeconds))) != nil else {
                return
            }
            stalledKey = waited
        }
        .onChange(of: page == .done, initial: true) { _, isDone in
            if isDone { hasSucceeded = true }
        }
        .sensoryFeedback(.success, trigger: hasSucceeded) { !$0 && $1 }
        .onDisappear {
            store.endTailnetSignIn()
        }
    }

    private var nodeName: String {
        TailnetNodeName.vetroNode(deviceName: store.clientDeviceName).rawValue
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .signingIn:
            if let offer = store.signInApprovalOffer {
                SignInApprovalSection(store: store, offer: offer, isForChosenMac: offer.isFor(mac))
            } else if let mac, let account = mac.signerLoginName {
                KitCard {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "person.crop.circle", tint: .blue),
                        verbatimTitle: String(localized: "\(mac.hostName) uses \(account).")
                    )
                }
            }
            signInRow
        case .checking:
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark", tint: .green),
                    title: "Signed in to Tailscale",
                    subtitle: stalledKey == stallKey
                        ? "The Mac does not answer through Tailscale yet. Make sure that it is awake."
                        : "Vetro looks for the Mac now."
                ) {
                    if stalledKey != stallKey { ProgressView() }
                }
            }
            if stalledKey == stallKey {
                KitPrimaryButton(title: "Done") { dismiss() }
            }
        case .macIsMissing:
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "checkmark", tint: .green),
                    title: "Signed in to Tailscale",
                    subtitle: "Now sign in on the Mac too. Open Settings in Vetro there, then Remote Access."
                )
            }
            KitPrimaryButton(title: "Done") { dismiss() }
        case let .solve(reach):
            TailnetJoinCardView(store: store, reach: reach, hostName: mac?.hostName ?? "Mac", retryHost: mac)
        case .done:
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(KitTint.green.color)
                    .accessibilityHidden(true)
                Text(mac.map { "\($0.hostName) now works from anywhere" } ?? "Signed in to Tailscale")
                    .font(.title3.bold())
                    .foregroundStyle(palette.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                Text("Your Mac must be awake to answer.")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            KitPrimaryButton(title: "Done") { dismiss() }
        }
    }

    @ViewBuilder
    private var signInRow: some View {
        switch TailnetSignInLine(
            state: store.signInSheetNodeState,
            isStalled: stalledKey == stallKey,
            isBrowserClosed: awaitingSignInURL != nil && browserPrompt == nil
        ) {
        case .continueSignIn:
            if store.signInApprovalOffer == nil {
                KitPrimaryButton(title: "Continue Sign-In", action: signInHere)
            } else {
                KitCard { KitActionRow(title: "Sign In Here", action: signInHere) }
            }
        case .signIn:
            KitPrimaryButton(title: TailnetJoinAction.signIn.title) { start() }
        case let .progress(line):
            HStack(spacing: 10) {
                ProgressView()
                Text(line)
                    .foregroundStyle(palette.textSecondary.color)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        case let .blocked(reason):
            blockedRow(reason: reason, action: .retry) { start() }
        case let .signInAgain(reason):
            blockedRow(reason: reason, action: .signInAgain) {
                Task {
                    if await store.resetTailnetState() { start() }
                }
            }
        case nil:
            EmptyView()
        }
    }

    private func blockedRow(
        reason: LocalizedStringResource,
        action: TailnetJoinAction,
        perform: @escaping () -> Void
    ) -> some View {
        KitCard {
            KitRow(glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution), title: reason)
            KitActionRow(title: action.title, action: perform)
        }
    }

    private var signInPrompt: Binding<SafariSignInPrompt?> {
        Binding(
            get: { browserPrompt },
            set: { prompt in
                if prompt == nil {
                    closedSignInURL = awaitingSignInURL
                }
            }
        )
    }

    private func signInHere() {
        closedSignInURL = nil
        signInHereURL = awaitingSignInURL
    }

    private func start() {
        attempt &+= 1
        closedSignInURL = nil
        let name = store.clientDeviceName
        Task { await store.signInToTailnet(deviceName: name) }
    }
}

struct SafariSignInPrompt: Identifiable, Equatable {
    let url: URL

    init?(url: URL) {
        guard case let .success(approved) = checkSignInApprovalURL(url.absoluteString) else {
            return nil
        }
        self.url = approved.url
    }

    var id: URL {
        url
    }
}

private struct SafariSignInView: UIViewControllerRepresentable {
    let prompt: SafariSignInPrompt

    func makeUIViewController(context _: Context) -> SFSafariViewController {
        SFSafariViewController(url: prompt.url)
    }

    func updateUIViewController(_: SFSafariViewController, context _: Context) {}
}
