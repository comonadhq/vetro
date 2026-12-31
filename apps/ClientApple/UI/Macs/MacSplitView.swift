import NetworkAdapters
import SwiftUI

private let palette = KitPalette.standard

struct MacNavigation: Equatable {
    let width: CGFloat?
    let height: CGFloat?
    let gap: CGFloat

    init?(
        size: CGSize,
        bottomInset: CGFloat,
        division: FoldDivisionRegion?,
        isPad: Bool,
        isRegular: Bool,
        largeText: Bool
    ) {
        let narrowest: CGFloat = 300
        guard size.width >= 2 * narrowest, isPad ? isRegular : size.height + bottomInset >= 540 else { return nil }
        if let division, division.isActive {
            let crease = division.frame
            let margin = FoldGeometryAdapter.creaseClearance
            switch division.orientation {
            case .vertical:
                let left = crease.minX - margin
                let right = size.width - crease.maxX - margin
                guard min(left, right) >= narrowest else { return nil }
                width = left
                height = nil
                gap = crease.width + 2 * margin
            case .horizontal:
                let lower = size.height - crease.maxY - margin
                guard min(crease.minY - margin, lower) >= 180 else { return nil }
                width = nil
                height = lower
                gap = crease.height + 2 * margin
            }
        } else {
            width = min(largeText ? 380 : 320, size.width - narrowest)
            height = nil
            gap = 0
        }
    }
}

struct MacSplitView: View {
    let store: WorkspaceStore
    let navigation: MacNavigation
    @Binding var query: String
    let isSearching: Bool
    let bar: FirstScreenBar
    let onOpen: (PairedHostRecord, MacTarget) -> Void
    let onOpenPairing: (String?) -> Void
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void
    let onOpenHome: (FunctionHit) -> Void

    @FocusState private var isSearchFocused: Bool
    @Environment(\.pixelLength) private var pixelLength

    var body: some View {
        let isBesidePage = navigation.height == nil
        let layout = isBesidePage
            ? AnyLayout(HStackLayout(spacing: navigation.gap))
            : AnyLayout(VStackLayout(spacing: navigation.gap))
        layout {
            if isBesidePage { navigationPanel }
            detail
            if !isBesidePage { navigationPanel }
        }
        .background(palette.canvas.color.ignoresSafeArea())
        .onChange(of: store.endedSession) {
            if let ended = store.endOnAnotherPage {
                AccessibilityNotification.Announcement(ended.spokenSentence).post()
            }
        }
    }

    private var navigationPanel: some View {
        sidebar
            .safeAreaBar(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    bar
                    FirstScreenSearchField(query: $query, edge: .top, isFocused: $isSearchFocused)
                }
            }
            .frame(width: navigation.width, height: navigation.height)
            .overlay(alignment: .trailing) {
                if navigation.height == nil, navigation.gap == 0 {
                    palette.divider.color.frame(width: pixelLength).ignoresSafeArea()
                }
            }
            .accessibilitySortPriority(1)
    }

    @ViewBuilder
    private var detail: some View {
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
                        .padding(.trailing, KitMetrics.panelEnd)
                )
                .listRowSeparator(.hidden)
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
        .scrollContentBackground(.hidden)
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
        .padding(.trailing, 4)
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
