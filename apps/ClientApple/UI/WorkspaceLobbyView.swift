import SwiftUI
import TransportCore

private let palette = KitPalette.standard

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
        .task(id: store.macCheckReason) {
            await store.followMacs()
        }
        .refreshable {
            await store.checkMacsAgain()
        }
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
        let macs = store.orderedMacs(inGroupID: nil)
        let windows = macs.flatMap { mac in
            (store.recentWindows(of: mac)?.all ?? []).map { WindowHit(window: $0, mac: mac) }
        }
        let found = FirstScreenSearch(query: query, macs: macs, windows: windows, facts: store.functionFacts)
        if found.isEmpty {
            KitNoResults(query: query)
        }
        if !found.macs.isEmpty {
            KitSection(header: "Macs") {
                ForEach(found.macs) { host in
                    LobbyMacRow(
                        host: host,
                        state: store.macState(of: host),
                        onConnect: { open(host) },
                        onOpenDetails: { onOpenMacDetails(host) }
                    )
                }
            }
        }
        if !found.windows.isEmpty {
            KitSection(header: "Windows") {
                ForEach(found.windows) { hit in
                    MacWindowRow(
                        title: hit.window.shownTitle,
                        detail: "\(hit.mac.hostName) · \(hit.window.appName)"
                    ) { open(hit.mac, at: .window(hit.window)) }
                        .accessibilityIdentifier("lobby.window")
                }
            }
        }
        if !found.functions.isEmpty {
            KitSection(header: "Functions") {
                ForEach(found.functions) { hit in
                    FunctionHitRow(hit: hit, isOn: false) { onOpenHome(hit) }
                }
            }
        }
        if let mac = macs.first {
            KitCard {
                KitRow(
                    glyph: VetroFunction.commands.glyph,
                    title: "Search the menus of \(mac.hostName)",
                    action: { open(mac, at: .menus(word: query)) }
                )
                .accessibilityIdentifier("lobby.menus")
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
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color.white : palette.textPrimary.color)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(isSelected ? KitTint.blue.color : palette.card.color, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var pairedMacsCard: some View {
        let visibleHosts = store.orderedMacs(inGroupID: store.selectedGroupID)
        if visibleHosts.isEmpty {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "desktopcomputer", tint: .gray),
                    title: "No Macs in this group."
                )
            }
        } else {
            VStack(spacing: 12) {
                ForEach(visibleHosts) { host in
                    LobbyMacCard(
                        store: store,
                        host: host,
                        onOpen: { open(host, at: $0) },
                        onOpenDetails: { onOpenMacDetails(host) },
                        onOpenTailnetSignIn: onOpenTailnetSignIn
                    )
                }
            }
        }
    }

    private func open(_ host: PairedHostRecord, at target: MacTarget = .desktop) {
        store.openMac(host, at: target)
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
