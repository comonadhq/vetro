import SwiftUI

private let palette = KitPalette.standard

struct MacPageView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let isTyping: Bool
    let onOpen: (MacTarget) -> Void
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void

    @State private var removal = MacRemovalConfirmationState()
    @State private var isAskingForAccount = false
    @State private var hasTwoColumns = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isLargeText: Bool {
        dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        KitScrollPage(width: KitMetrics.pageWidth) {
            if isLargeText {
                top
            }
            windows
            MacDetailsSections(
                store: store,
                host: host,
                hasTwoColumns: hasTwoColumns && !isLargeText,
                isPageOpen: store.openPage != nil,
                removal: $removal,
                isAskingForAccount: $isAskingForAccount,
                onOpenTailnetSignIn: onOpenTailnetSignIn,
                onOpenPage: open
            )
        }
        .safeAreaBar(edge: .top, spacing: 0) {
            if !isLargeText {
                top
                    .frame(maxWidth: KitMetrics.pageWidth)
                    .padding(.horizontal, KitMetrics.rowInset)
                    .padding(.vertical, 12)
            }
        }
        .background(palette.canvas.color.ignoresSafeArea())
        .onChange(of: store.surfaceLaunchSheetDismissal) { removal.cancel() }
        .onChange(of: store.pairingEntry) { removal.cancel() }
        .onGeometryChange(for: Bool.self) { $0.size.width >= 680 } action: { hasTwoColumns = $0 }
    }

    private var top: some View {
        let showsStatus = store.isReconnecting(to: host) || (isLargeText && store.isWaitingForNetwork(of: host))
        return VStack(alignment: .leading, spacing: 16) {
            if showsStatus {
                ReconnectionCardView(store: store, isPageHeader: true)
            } else if isLargeText {
                icon
                name
                connectButton
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) {
                        icon
                        name
                        connectButton.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 16) {
                            icon
                            name
                        }
                        connectButton
                    }
                }
            }
            #if VETRO_WORD_LINE
                if store.canLendMicrophone(to: host) {
                    KitCard { LendMicrophoneRow(store: store, host: host) }
                }
            #endif
            FirstScreenNotices(store: store, mac: host, showsReconnection: !showsStatus)
            AwayCardView(store: store, host: host, showsHelp: false, onOpenSignIn: onOpenTailnetSignIn)
            if store.macToOfferAway?.publicKeyHex == host.publicKeyHex {
                DeviceReachCard(store: store, onOpenSignIn: onOpenTailnetSignIn)
            }
            AlertOfferCard(store: store)
        }
    }

    private var icon: some View {
        store.macGlyph(for: host).tile(size: 56)
    }

    private var name: some View {
        let state = store.macState(of: host)
        let activity = store.activity(of: host)
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: host.hostName)
                .kitType(.question)
                .foregroundStyle(palette.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("lobby.shownMac")
            MacStateLine(
                state: state,
                isNetworkCardShown: store.failoverStatus.isWaitingForNetwork,
                activity: activity
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: state.spokenLine(during: activity)))
            .accessibilityAddTraits(.isStaticText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var connectButton: some View {
        let signIn = store.macState(of: host).needsCloudflare ? MacDetailsPage.signIn(to: host) : nil
        let function = signIn == nil ? VetroFunction.connect : .cloudflareSignIn
        return KitPrimaryButton(title: function.title) {
            if let signIn {
                open(signIn)
            } else {
                onOpen(.desktop)
            }
        }
        .keyboardShortcut(
            store.takesReturn(isTyping: isTyping, isAsking: removal.pendingHost != nil || isAskingForAccount)
                ? .defaultAction : nil
        )
        .disabled(
            store.pendingConnectAttempt?.hostPublicKeyHex == host.publicKeyHex
                || store.isWaitingForNetwork(of: host)
        )
        .accessibilityHint(Text(function.sentence))
        .accessibilityIdentifier("lobby.connect")
    }

    private func open(_ page: MacDetailsPage) {
        store.openPage = .macDetailsPage(host, page)
    }

    @ViewBuilder
    private var windows: some View {
        let shown = store.recentWindows(of: host)?.shown ?? []
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                KitSectionHeader(title: "Windows")
                LazyVGrid(
                    columns: [GridItem(isLargeText ? .flexible() : .adaptive(minimum: 190), spacing: 12)],
                    spacing: 12
                ) {
                    ForEach(shown) { window in
                        MacWindowCard(window: window, artwork: store.artwork(for: window, on: host)) {
                            onOpen(.window(window))
                        }
                        .accessibilityHint("Opens this window of \(host.hostName).")
                        .accessibilityIdentifier("lobby.window")
                    }
                }
                .disabled(store.isWaitingForNetwork(of: host))
            }
        }
    }
}

private struct MacWindowCard: View {
    let window: RecentWindow
    let artwork: MacAppArtwork
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 40
    @ScaledMetric(relativeTo: .body) private var minHeight: CGFloat = 132
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                MacAppTile(artwork: artwork, size: min(tileSize, KitMetrics.largestTile))
                Spacer(minLength: 8)
                Text(verbatim: window.shownTitle)
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary.color)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                let detail = window.subtitle()
                Text(verbatim: detail ?? " ")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .accessibilityHidden(detail == nil)
            }
            .multilineTextAlignment(.leading)
            .padding(KitMetrics.rowInset)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .background(palette.card.color, in: .rect(cornerRadius: KitRadius.outer, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
