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
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void
    let onOpenHome: (FunctionHit) -> Void

    @State private var query: String

    init(
        store: WorkspaceStore,
        initialQuery: String = "",
        onOpenSettings: @escaping () -> Void,
        onOpenPairing: @escaping (String?) -> Void,
        onOpenMacDetails: @escaping (PairedHostRecord) -> Void,
        onOpenTailnetSignIn: @escaping (TailnetSignInSheet) -> Void,
        onOpenHome: @escaping (FunctionHit) -> Void
    ) {
        self.store = store
        self.onOpenSettings = onOpenSettings
        self.onOpenPairing = onOpenPairing
        self.onOpenMacDetails = onOpenMacDetails
        self.onOpenTailnetSignIn = onOpenTailnetSignIn
        self.onOpenHome = onOpenHome
        _query = State(initialValue: initialQuery)
    }

    private var isSearching: Bool {
        !store.pairedHosts.isEmpty && query.contains { !$0.isWhitespace }
    }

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

                if isSearching {
                    results
                } else {
                    macs
                }
            }
            .safeAreaBar(edge: .bottom, spacing: 0) {
                if !store.pairedHosts.isEmpty {
                    KitSearchField(
                        prompt: "Search Macs and Functions",
                        identifier: "lobby.searchField",
                        text: $query
                    )
                    .submitLabel(.search)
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

    @ViewBuilder
    private var macs: some View {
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

    @ViewBuilder
    private var results: some View {
        let found = FirstScreenSearch(query: query, macs: store.pairedHosts, facts: store.functionFacts)
        if found.isEmpty {
            KitNoResults(query: query)
        }
        if !found.macs.isEmpty {
            KitSection(header: "Macs") {
                ForEach(found.macs) { pairedMacRow($0) }
            }
        }
        if !found.functions.isEmpty {
            KitSection(header: "Functions") {
                ForEach(found.functions) { hit in
                    FunctionHitRow(hit: hit, isOn: false) { onOpenHome(hit) }
                }
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            KitBarButton(kind: .settings, action: onOpenSettings)
                .accessibilityIdentifier("lobby.settingsButton")
            Text("Vetro").kitBarTitle()
            KitBarButton(kind: .addMac) { onOpenPairing(nil) }
                .accessibilityIdentifier("lobby.addMacButton")
                .home(.pairing)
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

        return KitRow(
            glyph: KitRowGlyph(systemImage: kind.systemImage, tint: .blue),
            verbatimTitle: host.hostName,
            verbatimSubtitle: address,
            action: { Task { try? await store.connect(to: host) } },
            trailing: {
                HStack(spacing: 4) {
                    Text(statusWord)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                        .lineLimit(1)
                    Button {
                        onOpenMacDetails(host)
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.title3)
                            .foregroundStyle(palette.textAction.color)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, -6)
                    .accessibilityLabel("Details for \(host.hostName)")
                }
            }
        )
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
