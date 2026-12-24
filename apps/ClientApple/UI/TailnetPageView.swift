import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct TailnetPageView: View {
    let store: WorkspaceStore
    @State private var macNameToAsk: String?

    var body: some View {
        TailnetStallScope(phase: store.reachNodeState) { isStalled, onRetry in
            TailnetActionScope(store: store, retryHost: nil, onRetry: onRetry) { perform in
                KitScrollPage {
                    account(isHere: !store.isTailnetSignOutOffered) {
                        statusSection(isStalled: isStalled, perform: perform)
                    }
                    deviceNameSection
                        .home(.deviceName)
                    if let snapshot = store.tailnetStatus {
                        nodeSections(snapshot)
                    }
                    account(isHere: store.isTailnetSignOutOffered) {
                        signOutAndFootnoteSection(perform: perform)
                    }
                }
                .background(palette.canvas.color.ignoresSafeArea())
            }
        }
        .navigationTitle("Tailscale")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.tailnetPageDidOpen()
        }
    }

    @ViewBuilder
    private func account(isHere: Bool, @ViewBuilder content: () -> some View) -> some View {
        if isHere {
            content().home(.tailscaleAccount)
        } else {
            content()
        }
    }

    private func statusSection(
        isStalled: Bool,
        perform: @escaping (TailnetJoinAction) -> Void
    ) -> some View {
        let status = store.tailnetPageStatus(isStalled: isStalled)
        return KitCard {
            KitRow(
                glyph: KitRowGlyph(
                    systemImage: "point.3.connected.trianglepath.dotted",
                    tint: statusTint(for: status)
                ),
                title: status.title,
                subtitle: status.line
            ) {
                if status.showsProgress {
                    ProgressView()
                }
            }
            if let action = status.action {
                KitActionRow(title: action.title) {
                    perform(action)
                }
            }
            if let hint = store.tailnetExpiryHint {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "clock.badge.exclamationmark", tint: .orange),
                    title: hint.title,
                    subtitle: "Renew sign-in when it ends, or turn off key expiry for this device in the admin console."
                )
                KitActionRow(title: TailnetJoinAction.openAdminConsole.title) {
                    perform(.openAdminConsole)
                }
            }
            if let failure = store.tailnetSignOutFailure {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                    title: tailnetSignOutFailureLine(failure)
                )
            }
            remoteAccessToggle
        }
    }

    private func statusTint(for status: TailnetPageStatus) -> KitTint {
        switch status.tone {
        case .connected:
            .green
        case .attention:
            .orange
        case .neutral:
            .blue
        }
    }

    private var remoteAccessToggle: some View {
        FunctionSwitch(
            .remoteAccess,
            isOn: Binding(
                get: { store.isRemoteAccessOn },
                set: { isOn in
                    Task {
                        if case let .asksFirst(macName) = await store.changeRemoteAccess(to: isOn) {
                            macNameToAsk = macName
                        }
                    }
                }
            )
        )
        .confirmationDialog(
            "Turn Off Remote Access?",
            isPresented: Binding(get: { macNameToAsk != nil }, set: { if !$0 { macNameToAsk = nil } }),
            titleVisibility: .visible,
            presenting: macNameToAsk
        ) { _ in
            Button("Turn Off", role: .destructive) {
                Task { await store.setRemoteAccessOn(false) }
            }
        } message: { macName in
            Text("The Session with \(macName) uses Tailscale. It stops when you turn this off.")
        }
    }

    private var deviceNameFooter: LocalizedStringResource {
        if let macName = store.tailnetSessionMacName {
            return "The Session with \(macName) uses Tailscale. End it to change the name."
        }
        if let snapshot = store.tailnetStatus {
            return tailnetDeviceNameFooter(
                savedName: store.tailnetSettings.nodeName,
                returnedName: snapshot.node.nodeName
            )
        }
        let nodeName = TailnetNodeName.vetroNode(deviceName: store.clientDeviceName)
        return "This device joins your tailnet as \(nodeName.rawValue)."
    }

    private var deviceNameSection: some View {
        KitSection(footer: deviceNameFooter) {
            TailnetDeviceNameRow(store: store)
                .disabled(store.tailnetSessionMacName != nil)
        }
    }

    @ViewBuilder
    private func nodeSections(_ snapshot: TailnetStatusSnapshot) -> some View {
        KitSection(header: "Connection") {
            ForEach(tailnetConnectionRows(from: snapshot)) { row in
                switch row.value {
                case let .localized(value):
                    KitValueRow(title: row.title, value: value)
                case let .verbatim(value):
                    KitValueRow(title: row.title, verbatimValue: value)
                }
            }
        }
        let hosts = store.tailnetPageHosts
        if !hosts.isEmpty {
            KitSection(
                header: "Paired Macs",
                footer: """
                Direct is a straight path to the Mac, and it is the fastest. Peer relay means that another of your \
                devices carries the traffic. Relay means that a Tailscale relay server carries the traffic. Idle means \
                that no traffic flows now. Offline means that the Mac is not on the tailnet.
                """
            ) {
                ForEach(hosts) { host in
                    KitValueRow(verbatimTitle: host.nodeName, value: host.pathWord)
                }
            }
        }
    }

    @ViewBuilder
    private func signOutAndFootnoteSection(perform: @escaping (TailnetJoinAction) -> Void) -> some View {
        if store.isTailnetSignOutOffered {
            KitSection(footer: "Vetro is not made by Tailscale.") {
                KitActionRow(title: TailnetJoinAction.signOut.title, role: .destructive) {
                    perform(.signOut)
                }
            }
        } else {
            KitFooter(text: "Vetro is not made by Tailscale.")
        }
    }
}

private struct TailnetDeviceNameRow: View {
    let store: WorkspaceStore
    @State private var draft: String
    @FocusState private var isEditing: Bool

    init(store: WorkspaceStore) {
        self.store = store
        _draft = State(initialValue: store.clientDeviceName)
    }

    var body: some View {
        KitFieldRow(title: "Device name") {
            TextField("Device name", text: $draft)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($isEditing)
                .onSubmit(save)
        }
        .onChange(of: isEditing) { _, isEditing in
            if !isEditing {
                save()
            }
        }
        .onChange(of: store.clientDeviceName) { _, name in
            if !isEditing {
                draft = name
            }
        }
    }

    private func save() {
        let name = draft
        Task {
            await store.renameTailnetDevice(to: name)
            draft = store.clientDeviceName
        }
    }
}
