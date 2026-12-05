import NetworkAdapters
import SwiftUI
import TransportCore

struct TailnetPageView: View {
    let store: WorkspaceStore
    let onUpgrade: () -> Void

    var body: some View {
        TailnetStallScope(phase: store.reachNodeState) { isStalled, onRetry in
            TailnetActionScope(store: store, retryHost: nil, onUpgrade: onUpgrade, onRetry: onRetry) { perform in
                List {
                    Section {
                        TailnetPageStatusCard(status: store.tailnetPageStatus(isStalled: isStalled), onAction: perform)
                        if let hint = store.tailnetExpiryHint {
                            TailnetExpiryHintRow(hint: hint, onAction: perform)
                        }
                        if store.tailnetTier == .personal {
                            remoteAccessToggle
                        }
                    } footer: {
                        if let failure = store.tailnetSignOutFailure {
                            Label(tailnetSignOutFailureLine(failure), systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                    }
                    if store.tailnetTier == .personal {
                        deviceNameSection
                    }
                    if let snapshot = store.tailnetStatus {
                        nodeSections(snapshot)
                    }
                    if store.tailnetSettings.hasStoredSignIn {
                        Section {
                            Button(TailnetJoinAction.signOut.title, role: .destructive) {
                                perform(.signOut)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    Section {} footer: {
                        Text("Vetro is not made by Tailscale.")
                    }
                }
            }
        }
        .navigationTitle("Tailscale")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await store.tailnetPageDidOpen()
        }
    }

    private var remoteAccessToggle: some View {
        Toggle(
            isOn: Binding(
                get: { store.isRemoteAccessOn },
                set: { isOn in Task { await store.setRemoteAccessOn(isOn) } }
            )
        ) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Remote access")
                Text("Vetro reaches your tailnet by itself. No VPN app is needed.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var deviceNameSection: some View {
        Section {
            TailnetDeviceNameRow(store: store)
        } footer: {
            if let snapshot = store.tailnetStatus {
                Text(tailnetDeviceNameFooter(
                    savedName: store.tailnetSettings.nodeName,
                    returnedName: snapshot.node.nodeName
                ))
            } else {
                let nodeName = TailnetNodeName.vetroNode(deviceName: store.clientDeviceName)
                Text("This device joins your tailnet as \(nodeName.rawValue).")
            }
        }
    }

    @ViewBuilder
    private func nodeSections(_ snapshot: TailnetStatusSnapshot) -> some View {
        Section("Connection") {
            ForEach(tailnetConnectionRows(from: snapshot), id: \.title) { row in
                LabeledContent(row.title, value: row.value)
            }
        }
        let hosts = store.tailnetPageHosts
        if !hosts.isEmpty {
            Section {
                ForEach(hosts) { host in
                    LabeledContent(host.nodeName, value: host.pathWord)
                }
            } header: {
                Text("Paired Macs")
            } footer: {
                Text(
                    "Direct is a straight path to the Mac, and it is the fastest. "
                        + "Peer relay means that another of your devices carries the traffic. "
                        + "Relay means that a Tailscale relay server carries the traffic. "
                        + "Idle means that no traffic flows now. Offline means that the Mac is not on the tailnet."
                )
            }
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
        LabeledContent("Device name") {
            TextField("Device name", text: $draft)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(.secondary)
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

private struct TailnetExpiryHintRow: View {
    let hint: TailnetExpiryHint
    let onAction: (TailnetJoinAction) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "clock.badge.exclamationmark")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(hint.title)
                    .font(.subheadline.weight(.semibold))
                Text("Renew sign-in when it ends, or turn off key expiry for this device in the admin console.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(TailnetJoinAction.openAdminConsole.title) {
                    onAction(.openAdminConsole)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }
}

private struct TailnetPageStatusCard: View {
    let status: TailnetPageStatus
    let onAction: (TailnetJoinAction) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 36, height: 36)
                .background(Color(.tertiarySystemFill), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(status.title)
                    .font(.headline)
                Text(status.line)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = status.action {
                    Button(action.title) {
                        onAction(action)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .padding(.top, 4)
                }
            }
            Spacer(minLength: 0)
            if status.showsProgress {
                ProgressView()
            }
        }
        .padding(.vertical, 4)
    }
}
