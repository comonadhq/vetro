import SwiftUI
import TransportCore

struct WorkspaceLobbyView: View {
    let store: WorkspaceStore
    let onOpenInputCheck: () -> Void
    let onOpenPairing: () -> Void
    let onOpenGroupManager: () -> Void
    let onOpenConnectionCheck: (PairedHostRecord) -> Void
    let onOpenCloudflareAuth: (String) -> Void
    let onOpenUpgrade: (UpgradePromptReason) -> Void
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage = store.lastErrorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                deviceGroupsSection
                pairedHostsSection

                if !store.discoveredHosts.isEmpty {
                    discoveredHostsSection
                }

                RemoteAccessSection(store: store, onUpgrade: { onOpenUpgrade(.remoteTransport) })
                securityAndTierSection
            }
            .navigationTitle("Vetro")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onOpenInputCheck) {
                        Image(systemName: "keyboard")
                    }
                    .accessibilityLabel("Input Check")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: onOpenPairing) {
                        Label("Pair Mac", systemImage: "qrcode.viewfinder")
                    }
                }
            }
        }
    }

    private var deviceGroupsSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    groupChip(title: "All", isSelected: store.selectedGroupID == nil) {
                        store.selectedGroupID = nil
                    }
                    ForEach(store.deviceGroups) { group in
                        groupChip(title: group.name, isSelected: store.selectedGroupID == group.id) {
                            store.selectedGroupID = group.id
                        }
                    }
                    Button {
                        if store.entitlementSnapshot.canManageDeviceGroups {
                            onOpenGroupManager()
                        } else {
                            onOpenUpgrade(.deviceGroups)
                        }
                    } label: {
                        Label("Groups", systemImage: "folder.badge.plus")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text("Device Groups")
        }
    }

    private var pairedHostsSection: some View {
        let visibleHosts = store.hosts(inGroupID: store.selectedGroupID)
        return Section("Paired Macs") {
            if visibleHosts.isEmpty {
                ContentUnavailableView(
                    "No Paired Macs",
                    systemImage: "desktopcomputer",
                    description: Text("Pair a Mac on your local network using QR code or manual details.")
                )
            } else {
                ForEach(visibleHosts) { host in
                    pairedHostRow(host)
                }
            }
        }
    }

    private func pairedHostRow(_ host: PairedHostRecord) -> some View {
        let reach = store.tailnetReach(for: host)
        return VStack(alignment: .leading, spacing: 10) {
            pairedHostSummary(host, reach: reach)
            if reach != .ready {
                TailnetJoinCardView(
                    store: store,
                    reach: reach,
                    hostName: host.hostName,
                    retryHost: host,
                    onUpgrade: { host.tailscaleRoute.map { openUpgrade(for: $0, to: host) } },
                    onOpenSignIn: onOpenTailnetSignIn
                )
                .buttonStyle(.borderless)
            }
        }
        .contextMenu {
            hostContextMenu(for: host)
        }
        .swipeActions(edge: .trailing) {
            Button("Remove", role: .destructive) {
                Task { await store.removeHost(host) }
            }
        }
    }

    private func pairedHostSummary(_ host: PairedHostRecord, reach: TailnetReach) -> some View {
        let accessLevel = store.accessLevel(for: host)
        return HStack(spacing: 10) {
            Button {
                Task { try? await store.connect(to: host) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(host.hostName)
                                .font(.headline)
                            if accessLevel == .readOnlyDueToTierLimit {
                                Text("Read-Only")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.orange.opacity(0.18), in: Capsule())
                                    .foregroundStyle(.orange)
                            }
                        }
                        Text(host.tailnetRoute?.magicDNSName ?? host.endpoints.first ?? "Local Network")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 6) {
                            routeTags(for: host)
                        }
                    }
                    Spacer()
                    Text(TailnetReachSummary(reach: reach, hostName: host.hostName).word)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .buttonStyle(.plain)

            Button {
                onOpenConnectionCheck(host)
            } label: {
                Image(systemName: "waveform.path.ecg")
                    .font(.subheadline)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Connection Check")
        }
    }

    @ViewBuilder
    private func hostContextMenu(for host: PairedHostRecord) -> some View {
        Button {
            onOpenConnectionCheck(host)
        } label: {
            Label("Connection Check", systemImage: "waveform.path.ecg")
        }
        if let lanRoute = host.localNetworkRoute {
            Button("Connect via LAN") {
                Task { try? await store.connect(to: host, preferredRoute: lanRoute) }
            }
        }
        if let tailscaleRoute = host.tailscaleRoute {
            Button("Connect via Tailscale") {
                connect(to: host, over: tailscaleRoute)
            }
        }
        if let cfRoute = host.cloudflareNamedRoute {
            Button("Connect via Cloudflare") {
                connect(to: host, over: cfRoute)
            }
        }
        if let cfHostname = host.cloudflareNamedHostname {
            Button("Cloudflare Access Auth") {
                onOpenCloudflareAuth(cfHostname)
            }
        }
        if let quickRoute = host.cloudflareQuickRoute {
            Button("Connect via Quick Tunnel") {
                connect(to: host, over: quickRoute)
            }
        }
        if !store.deviceGroups.isEmpty {
            Button("Ungrouped") {
                Task { await store.assignHost(host, toGroupID: nil) }
            }
            ForEach(store.deviceGroups) { group in
                Button("Move to \(group.name)") {
                    Task { await store.assignHost(host, toGroupID: group.id) }
                }
            }
        }
    }

    private func connect(to host: PairedHostRecord, over route: TransportRoute) {
        switch store.access(to: host, over: route) {
        case .allowed:
            Task { try? await store.connect(to: host, preferredRoute: route) }
        case let .needsPersonal(denial):
            onOpenUpgrade(UpgradePromptReason(denial))
        }
    }

    private func openUpgrade(for route: TransportRoute, to host: PairedHostRecord) {
        if case let .needsPersonal(denial) = store.access(to: host, over: route) {
            onOpenUpgrade(UpgradePromptReason(denial))
        }
    }

    @ViewBuilder
    private func routeTags(for host: PairedHostRecord) -> some View {
        if host.localNetworkRoute != nil {
            routeTag("LAN", color: .secondary)
        }
        if let route = host.tailscaleRoute {
            routeTag("Tailscale", color: routeTagColor(.accentColor, for: route, to: host))
        }
        if let route = host.cloudflareNamedRoute {
            routeTag("Cloudflare", color: routeTagColor(.blue, for: route, to: host))
        }
        if let route = host.cloudflareQuickRoute {
            routeTag("Quick", color: routeTagColor(.teal, for: route, to: host))
        }
    }

    private func routeTagColor(_ allowed: Color, for route: TransportRoute, to host: PairedHostRecord) -> Color {
        store.access(to: host, over: route) == .allowed ? allowed : .orange
    }

    private func routeTag(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }

    private var discoveredHostsSection: some View {
        Section("Discovered on LAN") {
            ForEach(store.discoveredHosts, id: \.self) { host in
                HStack {
                    Label(host.serviceName, systemImage: "bonjour")
                    Spacer()
                    Text("Port \(host.port)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var securityAndTierSection: some View {
        Section("Security and Plan") {
            Toggle(
                "Face ID Lock",
                isOn: Binding(
                    get: { store.faceIDLockController.isLockEnabled },
                    set: { _ = store.faceIDLockController.setLockEnabled($0) }
                )
            )
            .disabled(
                store.faceIDLockController.isLocked
                    || (!store.faceIDLockController.isLockEnabled && !store.faceIDLockController.canUseBiometrics)
            )

            LabeledContent("Plan", value: store.entitlementSnapshot.tier.displayName)
                .font(.caption)

            if store.entitlementSnapshot.mode.requiresSubscriptionCheck,
               !store.entitlementSnapshot.hasUnlimitedHosts {
                Button("Upgrade to Vetro Personal") {
                    onOpenUpgrade(.manual)
                }
            }

            LabeledContent("Mode", value: ClientRuntimeInfo.statusSummary)
                .font(.caption)
        }
    }

    private func groupChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.accentColor : Color(.tertiarySystemBackground),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .buttonStyle(.plain)
    }
}
