import NetworkAdapters
import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct ConnectionCheckSheetView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    var onBack: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var connectErrorMessage: LocalizedStringResource?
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

    private var hostSubtitle: LocalizedStringResource {
        let count = host.parsedRoutes.count
        return "\(host.hostName) · \(count) routes"
    }

    var body: some View {
        KitSheet(
            title: "Connection Check",
            subtitle: hostSubtitle,
            onBack: onBack,
            onClose: {
                isSheetActive = false
                cancelOwnedConnectionCheck()
                dismiss()
            },
            content: {
                KitScrollPage {
                    KitSection(header: "Tailscale Network") {
                        TailnetReachCard(store: store, host: host)
                    }
                    routesSection
                    PlanWaitCard(store: store)
                    if let connectErrorMessage {
                        KitCard {
                            KitRow(
                                glyph: KitRowGlyph(systemImage: "exclamationmark.triangle.fill", tint: .caution),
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
                    KitRow(title: "Checking each way to this Mac…") {
                        ProgressView()
                    }
                } else {
                    KitRow(
                        title: host.parsedRoutes.isEmpty
                            ? "This Mac has no saved address. Pair it again."
                            : "The check did not start. Try again."
                    )
                }
            } else {
                ForEach(displayedResults) { result in
                    ConnectionCheckRouteRow(
                        result: result,
                        guide: store.routeGuide(result, for: host),
                        isConnectingThisRoute: connectingRoute == result.route,
                        isConnectingAnyRoute: connectingRoute != nil,
                        onConnect: { connect(using: result.route) },
                        onConfigureCloudflare: { cloudflareAuthHostname = $0 }
                    )
                }
            }
        }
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
                if error != .needsPlan {
                    connectErrorMessage = error.userMessage
                }
            } catch {
                connectErrorMessage = ConnectionProblem.text(of: error)
            }
        }
    }
}

private struct ConnectionCheckRouteAction {
    let title: LocalizedStringResource
    let disabled: Bool
    let perform: () -> Void
}

private struct ConnectionCheckRouteRow: View {
    let result: RouteDiagnosticResult
    let guide: RouteGuide?
    let isConnectingThisRoute: Bool
    let isConnectingAnyRoute: Bool
    let onConnect: () -> Void
    let onConfigureCloudflare: (String) -> Void

    @ScaledMetric(relativeTo: .body) private var tileSize: CGFloat = 30
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let isStacked = dynamicTypeSize.isAccessibilitySize
        let row = isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: KitMetrics.tileGap))
        row {
            KitGlyphTile(
                systemImage: glyphName,
                tint: glyphTint,
                size: isStacked ? min(tileSize, KitMetrics.largestTile) : tileSize
            )
            .padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 6) {
                    nameLine
                    Text(verbatim: result.route.canonicalString)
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
                }
                .accessibilityElement(children: .combine)
                if let action = routeAction {
                    Button(action: action.perform) {
                        Text(action.title)
                            .frame(minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(
                        action.disabled ? palette.textSecondary.color : palette.textAction.color
                    )
                    .buttonStyle(.plain)
                    .disabled(action.disabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, KitMetrics.rowInset)
        .padding(.vertical, 12)
        .containerValue(
            \.kitDividerLeading,
            isStacked ? KitMetrics.rowInset : KitMetrics.rowInset + tileSize + KitMetrics.tileGap
        )
    }

    private var nameLine: some View {
        let title = Text(result.route.localizedDisplayName)
            .font(.body)
            .foregroundStyle(palette.textPrimary.color)
        return ViewThatFits(in: .horizontal) {
            if !dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 8) {
                    title.fixedSize()
                    Spacer(minLength: 0)
                    statusBadge.fixedSize()
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                title
                statusBadge
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
            .indigo
        }
    }

    private var detailLine: LocalizedStringResource? {
        result.status.localizedDetail
    }

    private var routeAction: ConnectionCheckRouteAction? {
        if case .reachable = result.status {
            return ConnectionCheckRouteAction(
                title: isConnectingThisRoute ? "Connecting..." : "Connect via \(result.route.localizedDisplayName)",
                disabled: isConnectingAnyRoute,
                perform: onConnect
            )
        }
        return result.cloudflareSignInHostname.map { hostname in
            ConnectionCheckRouteAction(
                title: VetroFunction.cloudflareSignIn.title,
                disabled: isConnectingAnyRoute,
                perform: { onConfigureCloudflare(hostname) }
            )
        }
    }

    private var statusBadge: some View {
        let dotColor: Color = switch result.status {
        case .reachable:
            KitTint.green.color
        case .authFailed, .peerDeniedByHost:
            KitTint.red.color
        case .unreachable:
            KitTint.gray.color
        }
        return HStack(spacing: 5) {
            if let guide {
                RouteGuideView(guide: guide, namesRoute: false)
            } else {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
            }
            Text(result.status.localizedBadgeTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.textBadge.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(palette.badge.color, in: .capsule)
    }
}

private struct TailnetReachCard: View {
    let store: WorkspaceStore
    let host: PairedHostRecord

    var body: some View {
        let reach = store.tailnetReach(for: host)
        TailnetStallScope(phase: reach) { isStalled, onRetry in
            let summary = TailnetReachSummary(reach: reach, hostName: host.hostName, isStalled: isStalled)
            TailnetActionScope(store: store, retryHost: host, onRetry: onRetry) { perform in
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
            .caution
        case .lanOnly, .turnOn, .signIn, .renew, .finishSignIn,
             .awaitingApproval, .contactingTailscale, .findingRoute:
            .blue
        }
    }
}
