import NetworkAdapters
import SwiftUI
import TransportCore

struct ConnectionCheckSheetView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let onUpgrade: (UpgradePromptReason) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var connectErrorMessage: String?
    @State private var cloudflareAuthHostname: String?

    var body: some View {
        NavigationStack {
            List {
                hostSummarySection
                Section("Tailnet") {
                    TailnetReachCard(store: store, host: host, onUpgrade: openUpgrade)
                }
                routesSection
                if let connectErrorMessage {
                    Section {
                        Label(connectErrorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle("Connection Check")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        store.cancelConnectionCheck()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Run Again") {
                        Task { await store.runConnectionCheck(for: host) }
                    }
                    .disabled(store.isRunningConnectionCheck)
                }
            }
            .task(id: host.publicKeyHex) {
                await store.runConnectionCheck(for: host)
            }
            .onDisappear {
                store.cancelConnectionCheck()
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
                        Task { await store.runConnectionCheck(for: host) }
                    }
                }
            }
        }
    }

    private var hostSummarySection: some View {
        Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.hostName)
                        .font(.headline)
                    Text("\(host.parsedRoutes.count) configured route(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if store.isRunningConnectionCheck {
                    ProgressView()
                }
            }
        }
    }

    private var routesSection: some View {
        Section("Routes") {
            if store.diagnosticResults.isEmpty {
                if store.isRunningConnectionCheck {
                    Text("Checking saved routes...")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("No saved routes for this Mac.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(store.diagnosticResults) { result in
                    routeRow(result)
                }
            }
        }
    }

    private func routeRow(_ result: RouteDiagnosticResult) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Label(result.label, systemImage: iconName(for: result.route))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                statusBadge(result.status)
            }
            Text(result.route.canonicalString)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            routeFooter(result)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func routeFooter(_ result: RouteDiagnosticResult) -> some View {
        switch result.status {
        case .reachable:
            Button("Connect via \(result.label)") {
                connect(using: result.route)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        case let .tierRestricted(reason):
            Text(reason)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Upgrade to Vetro Personal") {
                openUpgrade(for: result.route)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        case let .authFailed(reason):
            Text(reason)
                .font(.caption)
                .foregroundStyle(.secondary)
            if case let .cloudflareNamedTunnel(hostname) = result.route {
                Button("Configure Cloudflare Access") {
                    cloudflareAuthHostname = hostname
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        case let .peerDeniedByHost(reason), let .unreachable(reason), let .unsupportedInRelease(reason):
            Text(reason)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func statusBadge(_ status: RouteDiagnosticStatus) -> some View {
        let title: String
        let color: Color
        switch status {
        case let .reachable(latencyMs):
            title = "Reachable · \(latencyMs) ms"
            color = .green
        case .tierRestricted:
            title = "Vetro Personal Required"
            color = .orange
        case .authFailed:
            title = "Auth Failed"
            color = .red
        case .peerDeniedByHost:
            title = "Denied by Host"
            color = .red
        case .unreachable:
            title = "Unreachable"
            color = .secondary
        case .unsupportedInRelease:
            title = "Unavailable"
            color = .secondary
        }
        return Text(title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private func iconName(for route: TransportRoute) -> String {
        switch route {
        case .localNetwork:
            "wifi"
        case .tailnet:
            "network"
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            "cloud"
        }
    }

    private func openUpgrade(for route: TransportRoute) {
        switch store.access(to: host, over: route) {
        case .allowed:
            Task { await store.runConnectionCheck(for: host) }
        case let .needsPersonal(denial):
            openUpgrade(store.upgradeReason(for: denial))
        }
    }

    private func openUpgrade(_ reason: UpgradePromptReason) {
        store.cancelConnectionCheck()
        dismiss()
        onUpgrade(reason)
    }

    private func connect(using route: TransportRoute) {
        connectErrorMessage = nil
        Task {
            do {
                store.cancelConnectionCheck()
                try await store.connect(to: host, preferredRoute: route)
                dismiss()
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

private struct TailnetReachCard: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let onUpgrade: (UpgradePromptReason) -> Void

    var body: some View {
        let reach = store.tailnetReach(for: host)
        TailnetStallScope(phase: reach) { isStalled, onRetry in
            let summary = TailnetReachSummary(reach: reach, hostName: host.hostName, isStalled: isStalled)
            TailnetActionScope(store: store, retryHost: host, onUpgrade: onUpgrade, onRetry: onRetry) { perform in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 28, height: 28)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(summary.word)
                            .font(.subheadline.weight(.semibold))
                        Text(summary.line)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let action = summary.action {
                            Button(action.title) {
                                perform(action)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            .padding(.top, 2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            }
        }
    }
}
