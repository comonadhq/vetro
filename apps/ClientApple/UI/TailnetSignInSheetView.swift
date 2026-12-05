import SafariServices
import SwiftUI
import TransportCore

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

    private var browserURL: URL? {
        guard hasStarted, let url = awaitingSignInURL, url != closedSignInURL,
              store.signInApprovalOffer == nil || signInHereURL == url
        else {
            return nil
        }
        return url
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Device name", text: $deviceName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .disabled(hasStarted)
                } header: {
                    Text("Name on your tailnet")
                } footer: {
                    Text("This device joins as \(nodeName.rawValue).")
                }

                if hasStarted, let offer = store.signInApprovalOffer {
                    SignInApprovalSection(store: store, offer: offer)
                }

                Section {
                    if hasStarted {
                        startedRow
                    } else {
                        Button("Sign in to your tailnet") {
                            start()
                        }
                    }
                } footer: {
                    Text("The Tailscale sign-in page opens here. Vetro is not made by Tailscale.")
                }
            }
            .navigationTitle("Remote Access")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
            .sheet(item: signInPrompt) { prompt in
                SafariSignInView(url: prompt.url)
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
    }

    @ViewBuilder
    private var startedRow: some View {
        switch TailnetSignInLine(
            state: store.signInSheetNodeState,
            isStalled: stalledKey == stallKey,
            isBrowserClosed: awaitingSignInURL != nil && browserURL == nil
        ) {
        case .continueSignIn:
            Button(store.signInApprovalOffer == nil ? "Continue Sign-In" : "Sign In Here") {
                closedSignInURL = nil
                signInHereURL = awaitingSignInURL
            }
        case .signIn:
            Button(TailnetJoinAction.signIn.title) {
                start()
            }
        case let .progress(line):
            HStack(spacing: 10) {
                ProgressView()
                Text(line)
                    .foregroundStyle(.secondary)
            }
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
        reason: String,
        action: TailnetJoinAction,
        perform: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(reason, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Button(action.title, action: perform)
        }
    }

    private var signInPrompt: Binding<SafariSignInPrompt?> {
        Binding(
            get: {
                browserURL.map(SafariSignInPrompt.init(url:))
            },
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

    var id: URL {
        url
    }
}

private struct SafariSignInView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context _: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_: SFSafariViewController, context _: Context) {}
}
