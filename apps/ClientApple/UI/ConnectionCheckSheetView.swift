import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct ConnectionCheckSheetView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let onUpgrade: (UpgradePromptReason) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var connectErrorMessage: String?
    @State private var connectingRoute: TransportRoute?
    @State private var cloudflareAuthHostname: String?
    @State private var checkGeneration = 0
    @State private var ownedCheckGeneration: UInt64?
    @State private var isSheetActive = true

    private var isCheckingThisHost: Bool {
        store.isRunningConnectionCheck && store.diagnosticHost?.publicKeyHex == host.publicKeyHex
    }

    static func displayedDiagnosticResults(
        for host: PairedHostRecord,
        diagnosticHost: PairedHostRecord?,
        results: [RouteDiagnosticResult]
    ) -> [RouteDiagnosticResult] {
        guard diagnosticHost?.publicKeyHex == host.publicKeyHex else {
            return []
        }
        return results
    }

    private var hostSubtitle: String {
        let count = host.parsedRoutes.count
        return "\(host.hostName) · \(count) \(count == 1 ? "route" : "routes")"
    }

    var body: some View {
        KitSheet(
            title: "Connection Check",
            subtitle: hostSubtitle,
            onClose: {
                isSheetActive = false
                cancelOwnedConnectionCheck()
                dismiss()
            },
            content: {
                KitScrollPage {
                    KitSection(header: "Tailnet") {
                        TailnetReachCard(store: store, host: host, onUpgrade: openUpgrade)
                    }
                    routesSection
                    if let connectErrorMessage {
                        KitCard {
                            KitRow(
                                glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .orange),
                                title: connectErrorMessage
                            )
                        }
                    }
                    KitCard {
                        KitActionRow(title: isCheckingThisHost ? "Checking..." : "Run Again") {
                            connectErrorMessage = nil
                            checkGeneration &+= 1
                        }
                        .disabled(isCheckingThisHost || connectingRoute != nil)
                    }
                }
            }
        )
        .task(id: "\(host.publicKeyHex)#\(checkGeneration)") {
            await store.runConnectionCheck(for: host) { generation in
                ownedCheckGeneration = generation
            }
        }
        .onDisappear {
            isSheetActive = false
            cancelOwnedConnectionCheck()
        }
        .sheet(
            isPresented: Binding(
                get: { cloudflareAuthHostname != nil },
                set: { presented in
                    if !presented {
                        cloudflareAuthHostname = nil
                    }
                }
            )
        ) {
            if let hostname = cloudflareAuthHostname {
                CloudflareAuthSheetView(store: store, hostname: hostname) {
                    guard isSheetActive else {
                        return
                    }
                    connectErrorMessage = nil
                    checkGeneration &+= 1
                }
            }
        }
    }

    private var routesSection: some View {
        let displayedResults = Self.displayedDiagnosticResults(
            for: host,
            diagnosticHost: store.diagnosticHost,
            results: store.diagnosticResults
        )
        return KitSection(header: "Routes") {
            if displayedResults.isEmpty {
                if isCheckingThisHost {
                    KitRow(title: "Checking saved routes...") {
                        ProgressView()
                    }
                } else {
                    KitRow(title: "No saved routes for this Mac.")
                }
            } else {
                ForEach(displayedResults) { result in
                    ConnectionCheckRouteRow(
                        result: result,
                        isConnectingThisRoute: connectingRoute == result.route,
                        isConnectingAnyRoute: connectingRoute != nil,
                        onConnect: { connect(using: result.route) },
                        onUpgrade: { openUpgrade(for: result.route) },
                        onConfigureCloudflare: { cloudflareAuthHostname = $0 }
                    )
                }
            }
        }
    }

    private func openUpgrade(for route: TransportRoute) {
        switch store.access(to: host, over: route) {
        case .allowed:
            checkGeneration &+= 1
        case let .needsPersonal(denial):
            openUpgrade(store.upgradeReason(for: denial))
        }
    }

    private func openUpgrade(_ reason: UpgradePromptReason) {
        isSheetActive = false
        cancelOwnedConnectionCheck()
        dismiss()
        onUpgrade(reason)
    }

    private func cancelOwnedConnectionCheck() {
        guard let generation = ownedCheckGeneration else {
            return
        }
        ownedCheckGeneration = nil
        store.cancelConnectionCheck(generation: generation, forHostPublicKeyHex: host.publicKeyHex)
    }

    private func connect(using route: TransportRoute) {
        guard connectingRoute == nil else {
            return
        }
        connectErrorMessage = nil
        connectingRoute = route
        Task {
            defer { connectingRoute = nil }
            do {
                cancelOwnedConnectionCheck()
                try await store.connect(to: host, preferredRoute: route, replacePendingConnect: true)
                if store.activeConnectedHostPublicKeyHex == host.publicKeyHex {
                    dismiss()
                }
            } catch let error as ClientPairingError {
                if case let .routeNeedsPersonal(denial) = error {
                    dismiss()
                    onUpgrade(store.upgradeReason(for: denial))
                    return
                }
                connectErrorMessage = error.userMessage
            } catch {
                connectErrorMessage = "\(error)"
            }
        }
    }
}

private struct ConnectionCheckRouteAction {
    let title: String
    let disabled: Bool
    let perform: () -> Void
}

private struct ConnectionCheckRouteRow: View {
    let result: RouteDiagnosticResult
    let isConnectingThisRoute: Bool
    let isConnectingAnyRoute: Bool
    let onConnect: () -> Void
    let onUpgrade: () -> Void
    let onConfigureCloudflare: (String) -> Void

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30

    var body: some View {
        HStack(alignment: .top, spacing: KitMetrics.tileGap) {
            KitGlyphTile(systemImage: glyphName, tint: glyphTint, size: tileSize)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(result.label)
                        .font(.body)
                        .foregroundStyle(palette.textPrimary.color)
                    Spacer(minLength: 4)
                    statusBadge
                }
                Text(result.route.canonicalString)
                    .font(.caption.monospaced())
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let detailLine {
                    Text(detailLine)
                        .font(.footnote)
                        .foregroundStyle(palette.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let action = routeAction {
                    Button(action.title, action: action.perform)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(
                            action.disabled ? palette.textSecondary.color : palette.textAction.color
                        )
                        .buttonStyle(.plain)
                        .disabled(action.disabled)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
        .containerValue(\.kitDividerLeading, KitMetrics.rowInset + tileSize + KitMetrics.tileGap)
    }

    private var glyphName: String {
        switch result.route {
        case .localNetwork:
            "wifi"
        case .tailnet:
            "point.3.connected.trianglepath.dotted"
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            "cloud.fill"
        }
    }

    private var glyphTint: KitTint {
        switch result.route {
        case .localNetwork:
            .blue
        case .tailnet:
            .teal
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            .orange
        }
    }

    private var detailLine: String? {
        switch result.status {
        case .reachable:
            nil
        case let .tierRestricted(reason),
             let .authFailed(reason),
             let .peerDeniedByHost(reason),
             let .unreachable(reason),
             let .unsupportedInRelease(reason):
            reason
        }
    }

    private var routeAction: ConnectionCheckRouteAction? {
        switch result.status {
        case .reachable:
            ConnectionCheckRouteAction(
                title: isConnectingThisRoute ? "Connecting..." : "Connect via \(result.label)",
                disabled: isConnectingAnyRoute,
                perform: onConnect
            )
        case .tierRestricted:
            ConnectionCheckRouteAction(
                title: "Upgrade to Vetro Personal",
                disabled: isConnectingAnyRoute,
                perform: onUpgrade
            )
        case .authFailed:
            if case let .cloudflareNamedTunnel(hostname) = result.route {
                ConnectionCheckRouteAction(
                    title: "Configure Cloudflare Access",
                    disabled: isConnectingAnyRoute,
                    perform: { onConfigureCloudflare(hostname) }
                )
            } else {
                nil
            }
        case .peerDeniedByHost, .unreachable, .unsupportedInRelease:
            nil
        }
    }

    private var statusBadge: some View {
        let (title, dotColor): (String, Color) = switch result.status {
        case let .reachable(latencyMs):
            ("Reachable · \(latencyMs) ms", KitTint.green.color)
        case .tierRestricted:
            ("Personal", KitTint.orange.color)
        case .authFailed:
            ("Auth Failed", KitTint.red.color)
        case .peerDeniedByHost:
            ("Denied", KitTint.red.color)
        case .unreachable:
            ("Unreachable", KitTint.gray.color)
        case .unsupportedInRelease:
            ("Unavailable", KitTint.gray.color)
        }
        return HStack(spacing: 5) {
            Circle()
                .fill(dotColor)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.textBadge.color)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(palette.badge.color, in: .capsule)
    }
}

private struct TailnetReachCard: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let onUpgrade: (UpgradePromptReason) -> Void

    var body: some View {
        let reach = store.tailnetReach(for: host)
        TailnetStallScope(phase: reach) { isStalled, onRetry in
            let summary = TailnetReachSummary(reach: reach, hostName: host.hostName, isStalled: isStalled)
            TailnetActionScope(store: store, retryHost: host, onUpgrade: onUpgrade, onRetry: onRetry) { perform in
                KitRow(
                    glyph: KitRowGlyph(
                        systemImage: "point.3.connected.trianglepath.dotted",
                        tint: tint(for: reach)
                    ),
                    title: summary.word,
                    subtitle: summary.line
                ) {
                    if reach == .ready || reach == .connected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(KitTint.green.color)
                            .accessibilityLabel("Ready")
                    } else if reach == .contactingTailscale || reach == .findingRoute, !isStalled {
                        ProgressView()
                    }
                }
                if let action = summary.action {
                    KitActionRow(title: action.title) {
                        perform(action)
                    }
                }
            }
        }
    }

    private func tint(for reach: TailnetReach) -> KitTint {
        switch reach {
        case .ready, .connected:
            .green
        case .wrongAccount, .offline, .failed:
            .orange
        case .lanOnly, .upgrade, .turnOn, .signIn, .renew, .finishSignIn,
             .awaitingApproval, .contactingTailscale, .findingRoute:
            .blue
        }
    }
}
