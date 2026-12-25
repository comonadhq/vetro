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
        .task(id: store.macCheckReason) {
            await store.followMacs()
        }
    }

    private var page: some View {
        KitScrollPage {
            if let wakeAttempt = store.pendingWakeAttempt {
                wakingCard(attempt: wakeAttempt)
            }
            if let attempt = store.pendingConnectAttempt {
                connectingCard(attempt: attempt)
            }
            if store.failoverStatus.isVisible {
                ReconnectionCardView(store: store)
            }
            if let ended = store.endedSession {
                SessionEndCardView(store: store, ended: ended)
            }
            if let errorMessage = store.lastErrorMessage {
                KitCard {
                    KitRow(
                        glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                        title: errorMessage
                    )
                }
            }
            if let stoppedFile = store.stoppedFileText {
                stoppedFileCard(stoppedFile)
            }
            if let mac = store.returnMac {
                KitCard {
                    KitActionRow(title: "Back to \(mac.hostName)") {
                        Task { await store.returnToMac() }
                    }
                }
            }
            if isSearching {
                results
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
    }

    @ToolbarContentBuilder
    private var bar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(action: onOpenSettings) { Label("Settings", systemImage: "gearshape") }
                .accessibilityIdentifier("lobby.settingsButton")
        }
        if !store.pairedHosts.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button { onOpenPairing(nil) } label: { Label("Add Mac", systemImage: "plus") }
                    .accessibilityIdentifier("lobby.addMacButton")
                    .home(.pairing)
            }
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
                        isNetworkCardShown: store.failoverStatus.isWaitingForNetwork,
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
        functionSection("Functions", found.functions.now)
        functionSection(
            "During a Session",
            found.functions.inSession,
            note: "Vetro opens the Mac first, and then the function."
        )
        KitCard { menusRow(macs) }
        functionSection("Not Available Now", found.functions.blocked)
    }

    @ViewBuilder
    private func functionSection(
        _ header: LocalizedStringResource,
        _ results: [FunctionResult],
        note: LocalizedStringResource? = nil
    ) -> some View {
        if !results.isEmpty {
            KitSection(header: header, note: note) {
                ForEach(results) { result in
                    FunctionResultRow(result: result, hint: note, open: onOpenHome)
                }
            }
        }
    }

    @ViewBuilder
    private func menusRow(_ macs: [PairedHostRecord]) -> some View {
        let title: LocalizedStringResource = "Search the Mac menus for “\(query)”"
        Group {
            if macs.count > 1 {
                Menu {
                    Section("Which Mac?") {
                        ForEach(macs) { mac in
                            Button { open(mac, at: .menus(word: query)) } label: { Text(verbatim: mac.hostName) }
                        }
                    }
                } label: {
                    KitRow(glyph: VetroFunction.commands.glyph, title: title) { KitMenuChevron() }
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
            } else if let mac = macs.first {
                KitRow(glyph: VetroFunction.commands.glyph, title: title) { open(mac, at: .menus(word: query)) }
            }
        }
        .accessibilityIdentifier("lobby.menus")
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
}

private extension WorkspaceLobbyView {
    func stoppedFileCard(_ text: LocalizedStringResource) -> some View {
        KitCard {
            KitRow(
                glyph: KitRowGlyph(systemImage: store.fileTransferProgress.symbolName, tint: .orange),
                title: text
            )
            KitActionRow(title: "Dismiss", action: store.dismissFileTransferProgress)
        }
    }

    func connectingCard(attempt: PendingConnectAttempt) -> some View {
        KitCard {
            KitRow(title: "Connecting to \(attempt.hostName)...") {
                ProgressView()
            }
            KitActionRow(title: "Cancel", role: .destructive) {
                Task { await store.cancelPendingConnect(token: attempt.token) }
            }
        }
    }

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

private struct FirstScreenSearchBar: ViewModifier {
    @Binding var query: String
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if sizeClass == .compact {
                    KitBottomEdge().frame(height: 0)
                }
            }
            .searchable(text: $query, prompt: "Search Macs and Functions")
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .toolbar {
                if sizeClass == .compact {
                    DefaultToolbarItem(kind: .search, placement: .bottomBar)
                }
            }
    }
}
