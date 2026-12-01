import SwiftUI

struct WorkspaceLobbyView: View {
    let store: WorkspaceStore
    let onOpenInputCheck: () -> Void
    let onOpenPairing: () -> Void
    let onOpenGroupManager: () -> Void
    let onOpenUpgrade: (UpgradePromptReason) -> Void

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
        let accessLevel = store.accessLevel(for: host)
        return Button {
            Task { try? await store.connect(to: host) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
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
                    Text(host.endpoints.first ?? "Local Network")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .contextMenu {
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
        .swipeActions(edge: .trailing) {
            Button("Remove", role: .destructive) {
                Task { await store.removeHost(host) }
            }
        }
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
