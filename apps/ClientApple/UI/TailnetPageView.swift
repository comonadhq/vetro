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
                        if store.tailnetTier == .personal {
                            remoteAccessToggle
                        }
                    }
                    if let snapshot = store.tailnetStatus {
                        nodeSections(snapshot)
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

    @ViewBuilder
    private func nodeSections(_ snapshot: TailnetStatusSnapshot) -> some View {
        Section {
            LabeledContent("Device name", value: snapshot.node.nodeName.rawValue)
        } footer: {
            Text(tailnetDeviceNameFooter(
                savedName: store.tailnetSettings.nodeName,
                returnedName: snapshot.node.nodeName
            ))
        }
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
