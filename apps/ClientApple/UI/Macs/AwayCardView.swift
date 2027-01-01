import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct AwayCardView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    var showsHelp = true
    var isStalled = false
    var onRetry: () -> Void = {}
    let onOpenSignIn: (TailnetSignInSheet) -> Void

    var body: some View {
        switch store.awayCard(of: host) {
        case .away:
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "house.fill", tint: .blue),
                    title: "\(host.hostName) works only on its own Wi-Fi now",
                    subtitle: "To reach it from here, set it up one time at the Mac. It takes about 2 minutes."
                )
                .accessibilityElement(children: .combine)
                KitActionRow(title: "Remind Me at the Mac") { store.setAwayWish(.remind, for: host) }
                    .accessibilityIdentifier("away.remind")
                KitActionRow(title: "Try Anyway") { store.openMac(host) }
            }
        case .back:
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "house.fill", tint: .green),
                    title: "You are back at \(host.hostName)",
                    subtitle: "Set it up for away from home now?"
                )
                .accessibilityElement(children: .combine)
                KitActionRow(title: "Set Up") {
                    store.setAwayWish(.closed, for: host)
                    store.openAwayPage(of: host)
                }
                KitActionRow(title: "Not Now") { store.setAwayWish(.closed, for: host) }
            }
        case let .help(reach) where showsHelp:
            ReachHelpCard(
                store: store,
                reach: reach,
                host: host,
                isStalled: isStalled,
                onRetry: onRetry,
                onOpenSignIn: onOpenSignIn
            )
        case .help, nil:
            EmptyView()
        }
    }
}

struct DeviceReachCard: View {
    let store: WorkspaceStore
    var page: PairedHostRecord?
    let onOpenSignIn: (TailnetSignInSheet) -> Void

    var body: some View {
        if let host = store.macOfDeviceReach(onPageOf: page) {
            if !(store.hasTailscaleStepInEndCard && store.notices(onPageOf: page).contains(.ended)) {
                ReachHelpCard(
                    store: store,
                    reach: store.tailnetReach(for: host),
                    host: host,
                    onOpenSignIn: onOpenSignIn
                )
            }
        } else if let host = store.macToOfferAway, page == nil || page?.publicKeyHex == host.publicKeyHex {
            KitCard {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "point.3.connected.trianglepath.dotted", tint: .blue),
                    title: "Open your Macs from anywhere",
                    subtitle: "Set it up one time to use them away from their Wi-Fi."
                )
                .accessibilityElement(children: .combine)
                KitActionRow(title: "Show Me How") { store.openAwayPage(of: host) }
                KitActionRow(title: "Not Now", action: store.closeAwayOffer)
            }
        }
    }
}

private struct ReachHelpCard: View {
    let store: WorkspaceStore
    let reach: TailnetReach
    let host: PairedHostRecord
    var isStalled = false
    var onRetry: () -> Void = {}
    let onOpenSignIn: (TailnetSignInSheet) -> Void

    var body: some View {
        if let card = TailnetJoinCard(reach: reach, hostName: host.hostName, isStalled: isStalled),
           card.action != nil {
            TailnetActionScope(
                store: store,
                retryHost: host,
                onRetry: onRetry,
                onOpenSignIn: onOpenSignIn
            ) { perform in
                TailnetJoinCardContent(card: card, onAction: perform)
            }
        }
    }
}

struct AwayLine: View {
    let store: WorkspaceStore
    let host: PairedHostRecord

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isReminderSet: Bool {
        store.away.wishes[host.publicKeyHex] == .remind && store.macState(of: host) == .missed(.awayFromItsWiFi)
    }

    var body: some View {
        let isLargeText = dynamicTypeSize.isAccessibilitySize
        let layout = isLargeText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 6))
        Button { store.openAwayPage(of: host) } label: {
            layout {
                Text(
                    isReminderSet
                        ? "Vetro reminds you at the Mac" : "Works on the same Wi-Fi"
                )
                .foregroundStyle(palette.textSecondary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    Text("Use It Anywhere").foregroundStyle(palette.textAction.color)
                    KitChevron()
                }
            }
            .font(.footnote)
            .padding(.horizontal, KitMetrics.rowInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("away.line")
    }
}

struct AwayMessage: View {
    static let text: LocalizedStringResource = "One more step to use this Mac away from home."

    let store: WorkspaceStore

    var body: some View {
        if let mac = store.macToFinishInSession {
            KitBanner {
                KitBannerSymbol(systemImage: "point.3.connected.trianglepath.dotted")
            } message: {
                Text(Self.text)
            } actions: {
                KitBannerButton(title: "Connect") { store.connectThisDevice(to: mac) }
                KitBannerButton(title: "Dismiss") { store.away.newInSession = nil }
            }
        }
    }
}
