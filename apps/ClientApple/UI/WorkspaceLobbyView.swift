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
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var textSize

    private var isSearching: Bool {
        !store.pairedHosts.isEmpty && query.contains { !$0.isWhitespace }
    }

    var body: some View {
        GeometryReader { proxy in
            let navigation = MacNavigation(
                size: proxy.size,
                bottomInset: proxy.safeAreaInsets.bottom,
                division: FoldGeometryAdapter.activeDivisionRegion(in: proxy),
                isPad: isPad,
                isRegular: width == .regular,
                largeText: textSize.isAccessibilitySize
            )
            Group {
                if let navigation, !store.pairedHosts.isEmpty {
                    MacSplitView(
                        store: store,
                        navigation: navigation,
                        query: $query,
                        isSearching: isSearching,
                        bar: bar(),
                        onOpen: open,
                        onOpenPairing: onOpenPairing,
                        onOpenTailnetSignIn: onOpenTailnetSignIn,
                        onOpenHome: onOpenHome
                    )
                } else if !isPad, proxy.size.width >= 500, !store.pairedHosts.isEmpty {
                    page.modifier(FirstScreenSearchBar(query: $query))
                        .safeAreaInset(edge: store.isLeftHanded ? .leading : .trailing, spacing: 0) {
                            bar(vertical: true)
                        }
                        .background(palette.canvas.color.ignoresSafeArea())
                } else {
                    list
                }
            }
            .onChange(of: navigation != nil && !store.pairedHosts.isEmpty, initial: true) { store.useSidebar($1) }
        }
        .kitSpeaking(store.isWaitingForPlan ? [PlanWait.text] : [])
        .kitAnnouncing(tryInTheList)
        .onChange(of: store.isSceneActive, initial: true) { _, isActive in
            if isActive { store.searchAgainAfterRefusal() }
        }
        .task(id: store.macCheckReason) {
            await store.followMacs()
        }
    }

    private var tryInTheList: LocalizedStringResource? {
        guard let attempt = store.pendingConnectAttempt, attempt.staysInList else {
            return nil
        }
        return "Connecting to \(attempt.hostName)..."
    }

    private func bar(vertical: Bool = false) -> FirstScreenBar {
        FirstScreenBar(
            store: store,
            vertical: vertical,
            onOpenSettings: onOpenSettings,
            onOpenPairing: onOpenPairing
        )
    }

    private var list: some View {
        Group {
            if store.pairedHosts.isEmpty {
                let isWide = isPad && width == .regular && !textSize.isAccessibilitySize
                FirstMacPage(store: store, isWide: isWide, onScan: onOpenPairing)
                    .safeAreaBar(edge: .bottom, spacing: 0) {
                        if !isWide { scanButton }
                    }
            } else {
                page.modifier(FirstScreenSearchBar(query: $query))
            }
        }
        .safeAreaBar(edge: .top, spacing: 0) { bar().padding(.bottom, 6) }
        .background(palette.canvas.color.ignoresSafeArea())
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
            FirstScreenNotices(
                store: store,
                macsInList: isSearching ? [] : store.orderedMacs(inGroupID: store.selectedGroupID),
                showsReconnection: reconnectingInList == nil
            )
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
        let layout = height == .compact
            ? AnyLayout(HStackLayout(spacing: 12))
            : AnyLayout(VStackLayout(spacing: 6))
        return layout {
            FirstMacScanButton(onScan: onOpenPairing)
            if !textSize.isAccessibilitySize {
                SampleMacButton(store: store)
            }
        }
        .frame(maxWidth: KitMetrics.sheetWidth)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background { KitBottomEdge() }
    }

    @ViewBuilder
    private var macs: some View {
        if !store.deviceGroups.isEmpty {
            DeviceGroupFilter(store: store)
        }
        pairedMacsCard
        if !store.newNearbyMacs.isEmpty {
            NearbyMacsSection(macs: store.newNearbyMacs, onPair: onOpenPairing)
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
                DeviceReachCard(store: store, onOpenSignIn: onOpenTailnetSignIn)
                AlertOfferCard(store: store)
            }
        }
    }

    private func open(_ host: PairedHostRecord, at target: MacTarget) {
        store.openMac(host, at: target)
    }
}

struct FirstScreenBar: View {
    let store: WorkspaceStore
    let vertical: Bool
    let onOpenSettings: () -> Void
    let onOpenPairing: (String?) -> Void

    var body: some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            settings
                .glassEffect(.regular.interactive(), in: .circle)
                .frame(maxWidth: vertical ? nil : .infinity, alignment: .leading)
            if !vertical {
                Text("Vetro")
                    .font(.headline)
                    .layoutPriority(1)
                    .accessibilityAddTraits(.isHeader)
            }
            if !store.pairedHosts.isEmpty {
                let group = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
                group {
                    NotificationsButton(store: store)
                    addMac
                }
                .glassEffect(.regular.interactive(), in: .capsule)
                .frame(maxWidth: vertical ? nil : .infinity, alignment: .trailing)
            } else {
                Color.clear.frame(maxWidth: vertical ? nil : .infinity, maxHeight: 44)
            }
        }
        .buttonStyle(.plain)
        .labelStyle(.iconOnly)
        .font(.title3)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.top, 6)
    }

    private var settings: some View {
        Button(action: onOpenSettings) {
            Label("Settings", systemImage: "gearshape")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityIdentifier("lobby.settingsButton")
    }

    private var addMac: some View {
        Button { onOpenPairing(nil) } label: {
            Label("Add Mac", systemImage: "plus")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityIdentifier("lobby.addMacButton")
        .home(.pairing)
    }
}
