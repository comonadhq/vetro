import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct LobbyMacCard: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let isReconnecting: Bool
    let onOpen: (MacTarget) -> Void
    let onOpenDetails: () -> Void
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void

    var body: some View {
        TailnetStallScope(phase: store.tailnetReach(for: host)) { isStalled, onRetry in
            TailnetActionScope(
                store: store,
                retryHost: host,
                onRetry: onRetry,
                onOpenSignIn: onOpenTailnetSignIn
            ) { perform in
                let notices = store.noticesInCard(of: host)
                VStack(spacing: 12) {
                    macAndWindows(with: notices, onTailscale: perform)
                    AwayCardView(
                        store: store,
                        host: host,
                        showsHelp: !notices.contains(.ended),
                        isStalled: isStalled,
                        onRetry: onRetry,
                        onOpenSignIn: onOpenTailnetSignIn
                    )
                }
            }
        }
    }

    private func macAndWindows(
        with notices: [FirstScreenNotice],
        onTailscale: @escaping (TailnetJoinAction) -> Void
    ) -> some View {
        let icon = store.macGlyph(for: host)
        let macSize = KitMetrics.largestTile
        let state = store.macState(of: host)
        let windows = store.windowsInReach(of: host)
        return KitCard {
            if isReconnecting {
                ReconnectionCardView(store: store).progress.padding(.trailing, 44)
                    .overlay(alignment: .trailing) {
                        Button(action: onOpenDetails) {
                            Image(systemName: "info.circle").font(.title3)
                                .frame(width: 44, height: 44).contentShape(.rect)
                        }
                        .accessibilityLabel("Details for \(host.hostName)")
                        .padding(.trailing, 10)
                    }
            } else {
                LobbyMacRow(
                    host: host,
                    icon: icon,
                    state: state,
                    isNetworkCardShown: store.failoverStatus.isWaitingForNetwork,
                    activity: store.activity(of: host),
                    canConnect: store.canConnect(to: host),
                    onConnect: { onOpen(.desktop) },
                    onSignIn: { store.openCloudflareSignIn(of: host) },
                    onOpenDetails: onOpenDetails,
                    headingIconSize: macSize,
                    guide: store.lobbyGuide(for: host)
                )
            }
            ForEach(notices, id: \.self) { notice in
                rows(of: notice, onTailscale: onTailscale)
            }
            ForEach(windows) { window in
                MacWindowRow(
                    window: window,
                    artwork: store.artwork(for: window, on: host),
                    placement: .underMac(iconSize: macSize, isFirst: windows.first?.id == window.id)
                ) {
                    onOpen(.window(window))
                }
                .accessibilityHint("Opens this window of \(host.hostName).")
                .accessibilityIdentifier("lobby.window")
                .disabled(store.isWaitingForNetwork(of: host))
            }
            #if VETRO_WORD_LINE
                LendMicrophoneRow(store: store, host: host)
            #endif
            if isReconnecting {
                ReconnectionCardView(store: store).cancel
            } else if store.offersAway(host) {
                AwayLine(store: store, host: host)
            }
        }
        .environment(\.kitTileColumn, macSize)
    }

    @ViewBuilder
    private func rows(
        of notice: FirstScreenNotice,
        onTailscale: @escaping (TailnetJoinAction) -> Void
    ) -> some View {
        switch notice {
        case .waking:
            KitActionRow(title: "Cancel", role: .refusal) { store.cancelPendingWake() }
        case .connecting:
            if let attempt = store.pendingConnectAttempt {
                KitActionRow(title: "Cancel", role: .refusal) {
                    Task { await store.cancelPendingConnect(token: attempt.token) }
                }
            }
        case .ended:
            if let ended = store.endedSession {
                SessionEndCardView(store: store, ended: ended).rows(namesTheMac: false, onTailscale: onTailscale)
            }
        case .reconnection, .planWait, .localNetworkOff, .problem, .unfinishedFile, .returnToMac:
            EmptyView()
        }
    }
}

struct LobbyMacRow: View {
    nonisolated static let asleepLine: LocalizedStringResource = "Asleep · Tap to try"

    let host: PairedHostRecord
    let icon: KitRowGlyph
    let state: MacState
    let isNetworkCardShown: Bool
    let activity: LocalizedStringResource?
    let canConnect: Bool
    let onConnect: () -> Void
    let onSignIn: () -> Void
    let onOpenDetails: () -> Void
    var headingIconSize: CGFloat?
    var guide: RouteGuide?

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var symbolSize: CGFloat = 38
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    tile
                    Spacer()
                    detailsButton
                }
                .padding(.top, 8)
                .padding(.horizontal, KitMetrics.rowInset)
                openButton {
                    nameAndState.padding(.leading, KitMetrics.rowInset)
                }
            }
        } else {
            HStack(spacing: 4) {
                openButton {
                    HStack(spacing: KitMetrics.tileGap) {
                        tile
                        nameAndState
                    }
                    .padding(.leading, KitMetrics.rowInset)
                }
                detailsButton.padding(.trailing, 10)
            }
        }
    }

    private var nameAndState: some View {
        MacNameAndState(
            name: host.hostName,
            state: state,
            isNetworkCardShown: isNetworkCardShown,
            activity: activity,
            asleepLine: Self.asleepLine,
            isHeading: headingIconSize != nil,
            guide: guide
        )
    }

    private var tile: some View {
        let size = headingIconSize ?? min(tileSize, KitMetrics.largestTile)
        return icon.tile(size: icon.artwork == nil ? min(symbolSize, size) : size)
            .frame(width: size)
    }

    private func openButton(@ViewBuilder label: () -> some View) -> some View {
        Button(action: state.needsCloudflare ? onSignIn : onConnect) {
            label()
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!canConnect)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(headingIconSize == nil ? .isButton : [.isButton, .isHeader])
        .accessibilityLabel(Text(verbatim: "\(host.hostName), \(state.spokenLine(during: activity))"))
        .modifier(SpokenRoute(guide: guide))
        .accessibilityHint(Text((state.needsCloudflare ? VetroFunction.cloudflareSignIn : .connect).sentence))
        .accessibilityIdentifier("lobby.mac")
    }

    private var detailsButton: some View {
        Button(action: onOpenDetails) {
            Image(systemName: "info.circle")
                .font(.title3)
                .foregroundStyle(palette.textAction.color)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Details for \(host.hostName)")
    }
}

struct MacNameAndState: View {
    let name: String
    let state: MacState
    let isNetworkCardShown: Bool
    var activity: LocalizedStringResource?
    var asleepLine: LocalizedStringResource?
    var isHeading = false
    var guide: RouteGuide?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: name)
                .font(isHeading ? .title3.weight(.semibold) : .body.weight(.medium))
                .foregroundStyle(palette.textPrimary.color)
            MacStateLine(
                state: state,
                isNetworkCardShown: isNetworkCardShown,
                activity: activity,
                asleepLine: asleepLine
            )
            if let guide { RouteGuideView(guide: guide) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MacStateLine: View {
    let state: MacState
    let isNetworkCardShown: Bool
    var activity: LocalizedStringResource?
    var asleepLine: LocalizedStringResource?
    @ScaledMetric(relativeTo: .subheadline) private var middleOfTheLetters: CGFloat = 5
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let parts = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 10))
        return parts {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Group {
                    if activity != nil {
                        ProgressView().controlSize(.mini)
                    } else if state == .checking {
                        Image(systemName: "circle.fill")
                            .resizable()
                            .frame(width: 8, height: 8)
                            .foregroundStyle(KitTint.blue.color)
                            .symbolEffect(.pulse, isActive: reduceMotion == false)
                            .accessibilityHidden(true)
                    } else {
                        Circle().fill(state.tint.color).frame(width: 8, height: 8)
                    }
                }
                .alignmentGuide(.firstTextBaseline) { [middleOfTheLetters] dot in
                    dot[VerticalAlignment.center] + middleOfTheLetters
                }
                Text(activity ?? line)
            }
            if activity == nil, let battery = state.battery {
                HStack(spacing: 4) {
                    Image(systemName: battery.systemImage)
                    Text(battery.share)
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(palette.textSecondary.color)
    }

    private var line: LocalizedStringResource {
        if case .known(.asleep, _) = state, let asleepLine { return asleepLine }
        return state.shortLine(isNetworkCardShown: isNetworkCardShown)
    }
}

extension MacState {
    var battery: MacBattery? {
        if case let .known(_, battery) = self { battery } else { nil }
    }

    func shortLine(isNetworkCardShown: Bool) -> LocalizedStringResource {
        isNetworkCardShown && self == .missed(.noNetwork) ? "No Network" : line
    }

    var line: LocalizedStringResource {
        switch self {
        case .known(.awake, _): "Ready"
        case .known(.locked, _): "Locked"
        case .known(.asleep, _): "Asleep"
        case .checking: "Checking"
        case .missed(.noAnswer): "No answer. It possibly sleeps."
        case .missed(.noAnswerHere): "No answer. It sleeps, or this is not its Wi-Fi."
        case .missed(.awayFromItsWiFi): "Away from its Wi-Fi"
        case .missed(.outOfReach): "Out of reach from here."
        case .missed(.noNetwork): "This device has no network."
        case .missed(.refused): "Cloudflare refuses this device."
        case .missed(.needsSignIn): "Sign in to Cloudflare to see it."
        }
    }

    var needsCloudflare: Bool {
        self == .missed(.needsSignIn) || self == .missed(.refused)
    }

    var spokenLine: String {
        let charge = battery.map { String(localized: "Battery \($0.share)") }
        let charging = battery?.isCharging == true ? String(localized: "Charging") : nil
        return [String(localized: line), charge, charging].compactMap(\.self).joined(separator: ", ")
    }

    func spokenLine(during activity: LocalizedStringResource?) -> String {
        activity.map { String(localized: $0) } ?? spokenLine
    }

    fileprivate var tint: KitTint {
        switch self {
        case .known(.awake, _): .green
        case .known(.locked, _): .indigo
        case .known(.asleep, _): .indigo
        case .checking, .missed: .gray
        }
    }
}

extension MacBattery {
    var share: String {
        (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    var systemImage: String {
        if isCharging {
            return "battery.100percent.bolt"
        }
        return switch percent {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}
