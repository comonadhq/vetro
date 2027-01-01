import SwiftUI
import TransportCore

private let palette = KitPalette.standard

extension MacDetailsPage {
    static func signIn(to host: PairedHostRecord) -> Self? {
        host.cloudflareNamedHostname.map { .cloudflareSignIn(hostname: $0) }
    }
}

struct WaysSection: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let isPageOpen: Bool
    let isAskingForAccount: Binding<Bool>
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void
    let onOpenPage: (MacDetailsPage) -> Void
    let onLeave: () -> Void

    @State private var openWay: MacWay?
    @State private var signedInTunnels: Set<String>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let reason = store.wayCheckReason(of: host, isPageOpen: isPageOpen)
        TailnetStallScope(phase: store.tailnetReach(for: host)) { isStalled, onRetry in
            let ways = store.ways(to: host, isStalled: isStalled)
            TailnetActionScope(
                store: store,
                retryHost: host,
                onRetry: onRetry,
                onOpenSignIn: onOpenTailnetSignIn,
                isAsking: isAskingForAccount,
                content: { perform in
                    KitSection(header: "Ways to \(host.hostName)") {
                        head(ways)
                        ForEach(ways.rows) { row in
                            wayRow(row)
                            if openWay == row.way {
                                addressRows(of: row)
                            }
                            if let step = row.step {
                                stepRow(step, perform: perform)
                            }
                        }
                        KitActionRow(title: ways.isChecking ? "Checking..." : "Check Again") {
                            check(isStalled: isStalled, perform: perform)
                        }
                        .disabled(ways.isChecking)
                        .home(.connectionCheck)
                    }
                }
            )
        }
        .task(id: reason) {
            signedInTunnels = await store.signedInTunnels(of: host)
            await store.checkWays(of: host, for: reason)
        }
        .onDisappear {
            store.cancelConnectionCheck(forHostPublicKeyHex: host.publicKeyHex)
        }
    }

    private func head(_ ways: MacWays) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            WayDiagram(way: ways.shownWay, state: ways.outlook.state)
                .accessibilityHidden(true)
                .frame(maxWidth: .infinity)
            Text(ways.outlook.sentence)
                .kitType(.section)
                .foregroundStyle(palette.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ways.sentence")
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private func wayRow(_ row: MacWayRow) -> some View {
        let isOpen = openWay == row.way
        let hasAddresses = !row.addresses.isEmpty
        let kitRow = KitRow(
            glyph: KitRowGlyph(systemImage: row.way.systemImage, tint: row.state == .works ? .blue : .gray),
            title: row.way.name,
            subtitle: row.line,
            action: hasAddresses ? { toggle(row.way) } : nil
        ) {
            HStack(spacing: 8) {
                if row.state == .looking {
                    ProgressView()
                        .accessibilityLabel(Text(WayState.looking.word))
                } else if let word = row.word {
                    Text(word)
                        .font(.subheadline)
                        .foregroundStyle(row.state == .works ? palette.textReady.color : palette.textSecondary.color)
                }
                if hasAddresses {
                    KitChevron()
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
            }
        }
        .multilineTextAlignment(.leading)
        if hasAddresses {
            kitRow
                .accessibilityValue(isOpen ? Text("Expanded") : Text("Collapsed"))
                .accessibilityIdentifier("ways.\(row.way)")
        } else {
            kitRow
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ways.\(row.way)")
        }
    }

    private func toggle(_ way: MacWay) {
        withAnimation(KitMotion.settle.animation(reduceMotion: reduceMotion)) {
            openWay = openWay == way ? nil : way
        }
    }

    @ViewBuilder
    private func addressRows(of row: MacWayRow) -> some View {
        ForEach(row.addresses) { address in
            KitRow(verbatimTitle: address.route.shownAddress, subtitle: address.added) {
                if let result = address.result {
                    HStack(spacing: 4) {
                        if let guide = store.routeGuide(result, for: host) {
                            RoutePathWord(guide: guide)
                        }
                        Text(result.status.localizedBadgeTitle)
                    }
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                }
            }
            .accessibilityElement(children: .combine)
        }
        if let route = row.routeToUse {
            KitActionRow(title: "Use This Way Now") {
                onLeave()
                store.openMac(host, over: route)
            }
        }
    }

    @ViewBuilder
    private func stepRow(_ step: WayStep, perform: @escaping (TailnetJoinAction) -> Void) -> some View {
        switch step {
        case .setUp:
            KitActionRow(title: "Set Up") { onOpenPage(.awayAccess) }
                .accessibilityIdentifier("details.setUpAway")
        case let .tailscale(action):
            KitActionRow(title: action.title) { perform(action) }
        case let .cloudflare(hostname):
            KitRow(
                title: VetroFunction.cloudflareSignIn.title,
                action: { onOpenPage(.cloudflareSignIn(hostname: hostname)) },
                trailing: { signInState(of: hostname) }
            )
            .multilineTextAlignment(.leading)
            .home(.cloudflareSignIn)
        }
    }

    private func signInState(of hostname: String) -> some View {
        HStack(spacing: 8) {
            if let signedInTunnels {
                let isSignedIn = signedInTunnels.contains(CloudflareAuthStore.normalizeHostname(hostname))
                (isSignedIn ? Text("Signed in") : Text("Signed out"))
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
            KitChevron()
        }
    }

    private func check(isStalled: Bool, perform: (TailnetJoinAction) -> Void) {
        let reach = store.tailnetReach(for: host)
        let summary = TailnetReachSummary(reach: reach, hostName: host.hostName, isStalled: isStalled)
        if summary.action == .retry {
            perform(.retry)
        }
        Task { await store.runConnectionCheck(for: host) }
    }
}
