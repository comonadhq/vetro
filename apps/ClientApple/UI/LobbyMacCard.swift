import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct LobbyMacCard: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let onOpen: (MacTarget) -> Void
    let onOpenDetails: () -> Void
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void

    var body: some View {
        VStack(spacing: 12) {
            KitCard {
                LobbyMacRow(
                    host: host,
                    state: store.macState(of: host),
                    isNetworkCardShown: store.failoverStatus.isWaitingForNetwork,
                    onConnect: { onOpen(.desktop) },
                    onOpenDetails: onOpenDetails
                )
                ForEach(store.recentWindows(of: host)?.shown ?? []) { window in
                    MacWindowRow(title: window.shownTitle, detail: window.appName) { onOpen(.window(window)) }
                        .accessibilityHint("Opens this window of \(host.hostName).")
                        .accessibilityIdentifier("lobby.window")
                }
            }
            let reach = store.tailnetReach(for: host)
            if reach != .ready, TailnetJoinCard(reach: reach, hostName: host.hostName, isStalled: false) != nil {
                TailnetJoinCardView(
                    store: store,
                    reach: reach,
                    hostName: host.hostName,
                    retryHost: host,
                    onOpenSignIn: onOpenTailnetSignIn
                )
            }
        }
    }
}

struct LobbyMacRow: View {
    let host: PairedHostRecord
    let state: MacState
    let isNetworkCardShown: Bool
    let onConnect: () -> Void
    let onOpenDetails: () -> Void

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30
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
                    texts.padding(.leading, KitMetrics.rowInset)
                }
            }
        } else {
            HStack(spacing: 4) {
                openButton {
                    HStack(spacing: KitMetrics.tileGap) {
                        tile
                        texts
                    }
                    .padding(.leading, KitMetrics.rowInset)
                }
                detailsButton.padding(.trailing, 10)
            }
        }
    }

    private var tile: some View {
        KitGlyphTile(
            systemImage: MacDeviceKind.resolve(for: host).systemImage,
            tint: .blue,
            size: min(tileSize, KitMetrics.largestTile)
        )
        .accessibilityHidden(true)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: host.hostName)
                .font(.body.weight(.medium))
                .foregroundStyle(palette.textPrimary.color)
            stateLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func openButton(@ViewBuilder label: () -> some View) -> some View {
        Button(action: state.needsCloudflare ? onOpenDetails : onConnect) {
            label()
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text(verbatim: spokenLine))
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

    private var stateLine: some View {
        let parts = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 10))
        return parts {
            HStack(spacing: 6) {
                if state == .checking {
                    ProgressView().controlSize(.mini)
                } else {
                    Circle().fill(state.tint.color).frame(width: 8, height: 8)
                }
                Text(isNetworkCardShown && state == .missed(.noNetwork) ? "No Network" : state.line)
            }
            if let battery = state.battery {
                HStack(spacing: 4) {
                    Image(systemName: battery.systemImage)
                    Text(battery.share)
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(palette.textSecondary.color)
    }

    private var spokenLine: String {
        let battery = state.battery.map { String(localized: "Battery \($0.share)") }
        let charging = state.battery?.isCharging == true ? String(localized: "Charging") : nil
        return [host.hostName, String(localized: state.line), battery, charging]
            .compactMap(\.self).joined(separator: ", ")
    }
}

extension MacState {
    var battery: MacBattery? {
        if case let .known(_, battery) = self { battery } else { nil }
    }

    var line: LocalizedStringResource {
        switch self {
        case .known(.awake, _): "Awake"
        case .known(.locked, _): "Locked"
        case .known(.asleep, _): "Asleep"
        case .checking: "Checking"
        case .missed(.noAnswer): "No answer. It possibly sleeps."
        case .missed(.outOfReach): "Out of reach from here."
        case .missed(.noNetwork): "This device has no network."
        case .missed(.refused): "Cloudflare refuses this device."
        case .missed(.needsSignIn): "Sign in to Cloudflare to see it."
        }
    }

    fileprivate var needsCloudflare: Bool {
        self == .missed(.needsSignIn) || self == .missed(.refused)
    }

    fileprivate var tint: KitTint {
        switch self {
        case .known(.awake, _): .green
        case .known(.locked, _): .orange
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
