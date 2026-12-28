import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct MacSplitView: View {
    let store: WorkspaceStore
    @Binding var query: String
    let isSearching: Bool
    let bar: FirstScreenBar
    let onOpen: (PairedHostRecord, MacTarget) -> Void
    let onOpenPairing: (String?) -> Void
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void
    let onOpenHome: (FunctionHit) -> Void

    @FocusState private var isSearchFocused: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar
                .safeAreaBar(edge: .top, spacing: 0) {
                    FirstScreenSearchField(query: $query, edge: .top, isFocused: $isSearchFocused)
                }
                .navigationTitle("Vetro")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { bar }
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(dynamicTypeSize.isAccessibilitySize ? 380 : 320)
        } detail: {
            Group {
                if let mac = store.shownMac {
                    MacPageView(
                        store: store,
                        host: mac,
                        isTyping: isSearchFocused,
                        onOpen: { onOpen(mac, $0) },
                        onOpenTailnetSignIn: onOpenTailnetSignIn
                    )
                    .id(mac.publicKeyHex)
                } else {
                    palette.canvas.color.ignoresSafeArea()
                }
            }
            .toolbarVisibility(.hidden, for: .navigationBar)
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: store.endedSession) {
            if let ended = store.endOnAnotherPage {
                AccessibilityNotification.Announcement(ended.spokenSentence).post()
            }
        }
    }

    @ViewBuilder
    private var sidebar: some View {
        if isSearching {
            KitScrollPage {
                FirstScreenResults(store: store, query: query, onOpen: onOpen, onOpenHome: onOpenHome)
            }
        } else {
            macs
        }
    }

    private var macs: some View {
        List(selection: shownKey) {
            if !store.deviceGroups.isEmpty {
                DeviceGroupFilter(store: store)
                    .selectionDisabled()
                    .listRowBackground(Color.clear)
            }
            let macs = store.macsInTheSidebar
            if macs.isEmpty {
                Text("No Macs in this group.")
                    .foregroundStyle(palette.textSecondary.color)
                    .selectionDisabled()
            }
            ForEach(macs) { mac in
                let isShown = mac.publicKeyHex == store.shownMac?.publicKeyHex
                MacSidebarRow(
                    name: mac.hostName,
                    icon: store.macGlyph(for: mac),
                    state: store.macState(of: mac),
                    guide: store.lobbyGuide(for: mac),
                    isNetworkCardShown: store.failoverStatus.isWaitingForNetwork,
                    activity: store.activity(of: mac),
                    hasNotice: store.hasNoticeOnAnotherPage(mac)
                )
                .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)
                .listRowBackground(
                    RoundedRectangle(cornerRadius: KitMetrics.cardRadius, style: .continuous)
                        .fill(isShown ? palette.card.color : .clear)
                )
            }
            if !store.newNearbyMacs.isEmpty {
                Section("Found on This Network") {
                    ForEach(store.newNearbyMacs, id: \.self) { mac in
                        Button { onOpenPairing(mac.serviceName) } label: {
                            Label(mac.serviceName, systemImage: "plus")
                        }
                        .accessibilityHint("Tap, then scan the code on this Mac.")
                        .selectionDisabled()
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .refreshable {
            await store.checkMacsAgain()
        }
    }

    private var shownKey: Binding<String?> {
        Binding(
            get: { store.shownMac?.publicKeyHex },
            set: { key in store.pairedHosts.first { $0.publicKeyHex == key }.map(store.showMac) }
        )
    }
}

struct MacNoticeMark: View {
    var body: some View {
        Image(systemName: "exclamationmark.triangle.fill")
            .foregroundStyle(KitPalette.standard.textCaution.color)
            .accessibilityLabel(Text("Has a message"))
    }
}

private struct MacSidebarRow: View {
    let name: String
    let icon: KitRowGlyph
    let state: MacState
    let guide: RouteGuide?
    let isNetworkCardShown: Bool
    let activity: LocalizedStringResource?
    let hasNotice: Bool

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 34
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            icon.tile(size: min(tileSize, KitMetrics.largestTile))
            MacNameAndState(
                name: name, state: state, isNetworkCardShown: isNetworkCardShown, activity: activity, guide: guide
            )
            if hasNotice {
                MacNoticeMark()
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: spokenLine))
        .modifier(SpokenRoute(guide: guide))
        .accessibilityIdentifier("lobby.mac")
    }

    private var spokenLine: String {
        let notice = hasNotice ? String(localized: "Has a message") : nil
        return [name, state.spokenLine(during: activity), notice]
            .compactMap(\.self).joined(separator: ", ")
    }
}
