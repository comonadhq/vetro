import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct WorkspaceLobbyView: View {
    let store: WorkspaceStore
    let isPad: Bool
    @Binding var query: String
    let onOpenSettings: () -> Void
    let onOpenPairing: (String?) -> Void
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void
    let onOpenHome: (FunctionHit) -> Void

    @Environment(\.horizontalSizeClass) private var width

    private var isSearching: Bool {
        !store.pairedHosts.isEmpty && query.contains { !$0.isWhitespace }
    }

    private var hasSidebar: Bool {
        isPad && width == .regular && !store.pairedHosts.isEmpty
    }

    var body: some View {
        Group {
            if hasSidebar {
                MacSplitView(
                    store: store,
                    query: $query,
                    isSearching: isSearching,
                    bar: bar,
                    onOpen: open,
                    onOpenPairing: onOpenPairing,
                    onOpenTailnetSignIn: onOpenTailnetSignIn,
                    onOpenHome: onOpenHome
                )
            } else {
                list
            }
        }
        .onChange(of: hasSidebar, initial: true) { store.useSidebar(hasSidebar) }
        .kitSpeaking(store.isWaitingForPlan ? [PlanWait.text] : [])
        .task(id: store.macCheckReason) {
            await store.followMacs()
        }
    }

    private var bar: FirstScreenBar {
        FirstScreenBar(
            store: store,
            hasMacs: !store.pairedHosts.isEmpty,
            onOpenSettings: onOpenSettings,
            onOpenPairing: onOpenPairing
        )
    }

    private var list: some View {
        NavigationStack {
            Group {
                if store.pairedHosts.isEmpty {
                    page.safeAreaBar(edge: .bottom, spacing: 0) { scanButton }
                } else {
                    page.modifier(FirstScreenSearchBar(query: $query))
                }
            }
            .background(palette.canvas.color.ignoresSafeArea())
            .navigationTitle("Vetro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { bar }
        }
    }

    private var reconnectingInList: String? {
        guard !isSearching, store.failoverStatus.isReconnecting,
              let target = store.failoverTargetHost,
              store.orderedMacs(inGroupID: store.selectedGroupID).first?.publicKeyHex == target.publicKeyHex,
              store.notices(onPageOf: nil).contains(.reconnection) else { return nil }
        return target.publicKeyHex
    }

    private var page: some View {
        KitScrollPage {
            FirstScreenNotices(store: store, showsReconnection: reconnectingInList == nil)
            if isSearching {
                FirstScreenResults(store: store, query: query, onOpen: open, onOpenHome: onOpenHome)
            } else {
                macs
            }
        }
        .refreshable {
            await store.checkMacsAgain()
        }
    }

    private var scanButton: some View {
        KitPrimaryButton(title: "Scan the Code", systemImage: "qrcode.viewfinder") {
            onOpenPairing(nil)
        }
        .accessibilityIdentifier("lobby.scanButton")
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background { KitBottomEdge() }
    }

    @ViewBuilder
    private var macs: some View {
        if store.pairedHosts.isEmpty {
            FirstMacView()
        } else {
            if !store.deviceGroups.isEmpty {
                DeviceGroupFilter(store: store)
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
                        isReconnecting: reconnectingInList == host.publicKeyHex,
                        onOpen: { open(host, at: $0) },
                        onOpenDetails: { store.showMac(host) },
                        onOpenTailnetSignIn: onOpenTailnetSignIn
                    )
                }
            }
        }
    }

    private func open(_ host: PairedHostRecord, at target: MacTarget) {
        store.openMac(host, at: target)
    }
}

struct FirstScreenBar: ToolbarContent {
    let store: WorkspaceStore
    let hasMacs: Bool
    let onOpenSettings: () -> Void
    let onOpenPairing: (String?) -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(action: onOpenSettings) { Label("Settings", systemImage: "gearshape") }
                .accessibilityIdentifier("lobby.settingsButton")
        }
        if hasMacs {
            ToolbarItem(placement: .topBarTrailing) { NotificationsButton(store: store) }
            ToolbarItem(placement: .topBarTrailing) {
                Button { onOpenPairing(nil) } label: { Label("Add Mac", systemImage: "plus") }
                    .accessibilityIdentifier("lobby.addMacButton")
                    .home(.pairing)
            }
        }
    }
}
