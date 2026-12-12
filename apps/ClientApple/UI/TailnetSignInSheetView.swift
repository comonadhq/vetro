import SafariServices
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct TailnetSignInSheetView: View {
    private struct StallKey: Equatable {
        let state: TailnetNodeState
        let attempt: Int
    }

    let store: WorkspaceStore
    @Environment(\.dismiss) private var dismiss
    @State private var deviceName: String
    @State private var hasStarted: Bool
    @State private var closedSignInURL: URL?
    @State private var signInHereURL: URL?
    @State private var attempt = 0
    @State private var stalledKey: StallKey?

    init(store: WorkspaceStore, hasStarted: Bool = false) {
        self.store = store
        _deviceName = State(initialValue: store.clientDeviceName)
        _hasStarted = State(initialValue: hasStarted)
    }

    private var nodeName: TailnetNodeName {
        TailnetNodeName.vetroNode(deviceName: deviceName)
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
        guard hasStarted, let url = awaitingSignInURL, url != closedSignInURL,
              store.signInApprovalOffer == nil || signInHereURL == url
        else {
            return nil
        }
        return SafariSignInPrompt(url: url)
    }

    var body: some View {
        KitSheet(
            title: "Remote Access",
            subtitle: "Sign in once, and Vetro reaches your Macs over your tailnet.",
            onClose: { dismiss() },
            content: {
                KitScrollPage {
                    KitSection(header: "Name on Your Tailnet", footer: "This device joins as \(nodeName.rawValue).") {
                        KitFieldRow(title: "Device Name") {
                            TextField("Device name", text: $deviceName)
                                .textInputAutocapitalization(.words)
                                .autocorrectionDisabled()
                                .disabled(hasStarted)
                        }
                    }
                    if hasStarted, let offer = store.signInApprovalOffer {
                        SignInApprovalSection(store: store, offer: offer)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        if hasStarted {
                            startedRow
                        } else {
                            KitPrimaryButton(title: "Sign in to your tailnet") {
                                start()
                            }
                        }
                        KitFooter(text: "The Tailscale sign-in page opens here. Vetro is not made by Tailscale.")
                    }
                }
            }
        )
        .sheet(item: signInPrompt) { prompt in
            SafariSignInView(prompt: prompt)
                .ignoresSafeArea()
        }
        .task(id: stallKey) {
            let waited = stallKey
            guard await (try? Task.sleep(for: .seconds(TailnetReachSummary.stallSeconds))) != nil else {
                return
            }
            stalledKey = waited
        }
        .onChange(of: store.tailnetNodeState) { _, state in
            guard hasStarted else {
                return
            }
            switch state {
            case .running, .awaitingApproval:
                dismiss()
            case .stopped, .starting, .signedOut, .awaitingLogin, .failed:
                break
            }
        }
        .onDisappear {
            store.endTailnetSignIn()
        }
    }

    @ViewBuilder
    private var startedRow: some View {
        switch TailnetSignInLine(
            state: store.signInSheetNodeState,
            isStalled: stalledKey == stallKey,
            isBrowserClosed: awaitingSignInURL != nil && browserPrompt == nil
        ) {
        case .continueSignIn:
            KitPrimaryButton(title: store.signInApprovalOffer == nil ? "Continue Sign-In" : "Sign In Here") {
                closedSignInURL = nil
                signInHereURL = awaitingSignInURL
            }
        case .signIn:
            KitPrimaryButton(title: TailnetJoinAction.signIn.title) {
                start()
            }
        case let .progress(line):
            HStack(spacing: 10) {
                ProgressView()
                Text(line)
                    .foregroundStyle(palette.textSecondary.color)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        case let .blocked(reason):
            blockedRow(reason: reason, action: .retry) {
                start()
            }
        case let .signInAgain(reason):
            blockedRow(reason: reason, action: .signInAgain) {
                Task {
                    if await store.resetTailnetState() {
                        start()
                    }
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
            KitRow(glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange), title: reason)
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

    private func start() {
        hasStarted = true
        attempt &+= 1
        closedSignInURL = nil
        let name = deviceName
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
