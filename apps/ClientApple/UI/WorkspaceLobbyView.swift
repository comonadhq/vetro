import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct LobbyMacChunk: Equatable, Identifiable, Sendable {
    let hosts: [PairedHostRecord]
    let reachCardHost: PairedHostRecord?
    let reachCardState: TailnetReach?

    var id: String {
        hosts.map(\.publicKeyHex).joined(separator: ",")
    }

    static func build(
        hosts: [PairedHostRecord],
        reach: (PairedHostRecord) -> TailnetReach
    ) -> [Self] {
        var chunks: [Self] = []
        var buffer: [PairedHostRecord] = []
        for host in hosts {
            buffer.append(host)
            let hostReach = reach(host)
            if hostReach != .ready,
               TailnetJoinCard(reach: hostReach, hostName: host.hostName, isStalled: false) != nil {
                chunks.append(Self(hosts: buffer, reachCardHost: host, reachCardState: hostReach))
                buffer = []
            }
        }
        if !buffer.isEmpty {
            chunks.append(Self(hosts: buffer, reachCardHost: nil, reachCardState: nil))
        }
        return chunks
    }
}

struct WorkspaceLobbyView: View {
    let store: WorkspaceStore
    let onOpenSettings: () -> Void
    let onOpenPairing: (String?) -> Void
    let onOpenMacDetails: (PairedHostRecord) -> Void
    let onOpenConnectionCheck: (PairedHostRecord) -> Void
    let onOpenCloudflareAuth: (String) -> Void
    let onOpenUpgrade: (UpgradePromptReason) -> Void
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void

    @ScaledMetric(relativeTo: .body) private var barButtonDiameter: CGFloat = 44

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            KitScrollPage {
                if let wakeAttempt = store.pendingWakeAttempt {
                    wakingCard(attempt: wakeAttempt)
                }
                if let attempt = store.pendingConnectAttempt {
                    connectingCard(attempt: attempt)
                }
                if let errorMessage = store.lastErrorMessage {
                    KitCard {
                        KitRow(
                            glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                            title: errorMessage
                        )
                    }
                }

                if store.pairedHosts.isEmpty {
                    FirstMacView()
                } else {
                    if !store.deviceGroups.isEmpty {
                        deviceGroupFilterRow
                    }
                    pairedMacsCard
                }

                if !store.newNearbyMacs.isEmpty {
                    NearbyMacsSection(macs: store.newNearbyMacs, onPair: onOpenPairing)
                }

                if store.pairedHosts.isEmpty {
                    MacSetupCard()
                }
            }
            if store.pairedHosts.isEmpty {
                KitPrimaryButton(title: "Scan the Code", systemImage: "qrcode.viewfinder") {
                    onOpenPairing(nil)
                }
                .accessibilityIdentifier("lobby.scanButton")
                .frame(maxWidth: KitMetrics.sheetWidth)
                .padding(.horizontal, KitMetrics.rowInset)
                .padding(.vertical, 12)
            }
        }
        .background(palette.canvas.color.ignoresSafeArea())
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            lobbyBarButton(systemImage: "gearshape", label: "Settings", identifier: "lobby.settingsButton") {
                onOpenSettings()
            }
            Text("Vetro")
                .font(.headline)
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            lobbyBarButton(systemImage: "plus", label: "Add Mac", identifier: "lobby.addMacButton") {
                onOpenPairing(nil)
            }
            .opacity(store.pairedHosts.isEmpty ? 0 : 1)
            .accessibilityHidden(store.pairedHosts.isEmpty)
            .disabled(store.pairedHosts.isEmpty)
        }
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.top, KitMetrics.rowInset)
        .padding(.bottom, 12)
        .frame(maxWidth: .infinity)
    }

    private func lobbyBarButton(
        systemImage: String,
        label: LocalizedStringResource,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: barButtonDiameter * 0.4, weight: .semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: barButtonDiameter, height: barButtonDiameter)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    private var deviceGroupFilterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                groupChip(label: Text("All"), isSelected: store.selectedGroupID == nil) {
                    store.selectedGroupID = nil
                }
                ForEach(store.deviceGroups) { group in
                    groupChip(label: Text(verbatim: group.name), isSelected: store.selectedGroupID == group.id) {
                        store.selectedGroupID = group.id
                    }
                }
            }
        }
    }

    private func groupChip(label: Text, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            label
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            isSelected ? KitTint.blue.color : palette.card.color,
            in: .capsule
        )
        .foregroundStyle(isSelected ? Color.white : palette.textPrimary.color)
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var pairedMacsCard: some View {
        let visibleHosts = store.hosts(inGroupID: store.selectedGroupID)
        if visibleHosts.isEmpty {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .gray),
                    title: "No Macs in this group."
                )
            }
        } else {
            let chunks = LobbyMacChunk.build(hosts: visibleHosts) { store.tailnetReach(for: $0) }
            VStack(spacing: 12) {
                ForEach(chunks) { chunk in
                    KitCard {
                        ForEach(chunk.hosts) { host in
                            pairedMacRow(host)
                        }
                    }
                    if let reachHost = chunk.reachCardHost, let reach = chunk.reachCardState {
                        TailnetJoinCardView(
                            store: store,
                            reach: reach,
                            hostName: reachHost.hostName,
                            retryHost: reachHost,
                            onUpgrade: onOpenUpgrade,
                            onOpenSignIn: onOpenTailnetSignIn
                        )
                    }
                }
            }
        }
    }

    private func pairedMacRow(_ host: PairedHostRecord) -> some View {
        let reach = store.tailnetReach(for: host)
        let kind = MacDeviceKind.resolve(for: host)
        let address = host.tailnetRoute?.magicDNSName ?? host.endpoints.first ?? String(localized: "Local Network")
        let statusWord = TailnetReachSummary(reach: reach, hostName: host.hostName).word
        let isReadOnly = store.accessLevel(for: host) == .readOnlyDueToTierLimit

        return KitRow(
            glyph: KitRowGlyph(systemImage: kind.systemImage, tint: .blue),
            verbatimTitle: host.hostName,
            verbatimSubtitle: address,
            action: { Task { try? await store.connect(to: host) } },
            trailing: {
                HStack(spacing: 10) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(statusWord)
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                            .lineLimit(1)
                        if isReadOnly {
                            Text("Read-Only")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(KitTint.orange.color)
                        }
                    }
                    Button {
                        onOpenMacDetails(host)
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.title3)
                            .foregroundStyle(palette.textAction.color)
                            .frame(width: 32, height: 32)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Details for \(host.hostName)")
                }
            }
        )
        .contextMenu {
            hostContextMenu(for: host)
        }
    }

    @ViewBuilder
    private func hostContextMenu(for host: PairedHostRecord) -> some View {
        Button {
            onOpenMacDetails(host)
        } label: {
            Label("Mac Details", systemImage: "info.circle")
        }
        Button {
            onOpenConnectionCheck(host)
        } label: {
            Label("Connection Check", systemImage: "waveform.path.ecg")
        }
        Button {
            Task { _ = await store.wakeHost(host) }
        } label: {
            Label("Wake Mac", systemImage: "sun.max.fill")
        }
        if let lanRoute = host.localNetworkRoute {
            Button("Connect via LAN") {
                Task { try? await store.connect(to: host, preferredRoute: lanRoute, replacePendingConnect: true) }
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
            Task { try? await store.connect(to: host, preferredRoute: route, replacePendingConnect: true) }
        case let .needsPersonal(denial):
            onOpenUpgrade(store.upgradeReason(for: denial))
        }
    }

    private func connectingCard(attempt: PendingConnectAttempt) -> some View {
        KitCard {
            KitRow(title: "Connecting to \(attempt.hostName)...") {
                ProgressView()
            }
            KitActionRow(title: "Cancel", role: .destructive) {
                Task { await store.cancelPendingConnect(token: attempt.token) }
            }
        }
    }
}

private extension WorkspaceLobbyView {
    func wakingCard(attempt: PendingWakeAttempt) -> some View {
        KitCard {
            KitRow(title: "Waking \(attempt.hostName)...") {
                ProgressView()
            }
            KitActionRow(title: "Cancel", role: .destructive) {
                store.cancelPendingWake()
            }
        }
    }
}
