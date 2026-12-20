import SwiftUI
import TransportCore

private let palette = KitPalette.standard

struct MacDetailsSheetView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    var onConnect: (() -> Void)?
    var onOpenConnectionCheck: () -> Void = {}
    var onOpenCloudflareAuth: (String) -> Void = { _ in }
    var onOpenUpgrade: (UpgradePromptReason) -> Void = { _ in }
    var onOpenTailnetSignIn: (TailnetSignInSheet) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @State private var selectedKind: MacDeviceKind
    @State private var removalState = MacRemovalConfirmationState()

    init(
        store: WorkspaceStore,
        host: PairedHostRecord,
        onConnect: (() -> Void)? = nil,
        onOpenConnectionCheck: @escaping () -> Void = {},
        onOpenCloudflareAuth: @escaping (String) -> Void = { _ in },
        onOpenUpgrade: @escaping (UpgradePromptReason) -> Void = { _ in },
        onOpenTailnetSignIn: @escaping (TailnetSignInSheet) -> Void = { _ in }
    ) {
        self.store = store
        self.host = host
        self.onConnect = onConnect
        self.onOpenConnectionCheck = onOpenConnectionCheck
        self.onOpenCloudflareAuth = onOpenCloudflareAuth
        self.onOpenUpgrade = onOpenUpgrade
        self.onOpenTailnetSignIn = onOpenTailnetSignIn
        _selectedKind = State(initialValue: MacDeviceKind.resolve(for: host))
    }

    private var currentHost: PairedHostRecord {
        store.pairedHosts.first { $0.publicKeyHex == host.publicKeyHex } ?? host
    }

    private var primaryAddress: String {
        currentHost.tailnetRoute?.magicDNSName ?? currentHost.endpoints.first ?? String(localized: "Local Network")
    }

    var body: some View {
        let activeHost = currentHost
        let reach = store.tailnetReach(for: activeHost)
        let routes = MacDetailsModel.routeRows(for: activeHost, in: store)

        KitSheet(
            verbatimTitle: activeHost.hostName,
            verbatimSubtitle: primaryAddress,
            onClose: { dismiss() },
            content: {
                KitScrollPage {
                    reachSection(host: activeHost, reach: reach)
                    routesSection(routes)
                    detailsSection(host: activeHost)
                    actionsSection(host: activeHost)
                    removeSection(host: activeHost)
                }
            }
        )
        .confirmationDialog(
            "Remove \(removalState.pendingHost?.hostName ?? activeHost.hostName)?",
            isPresented: Binding(
                get: { removalState.pendingHost != nil },
                set: { presented in
                    if !presented {
                        removalState.cancel()
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove Mac", role: .destructive) {
                if let hostToRemove = removalState.takePendingHost() {
                    Task {
                        await store.removeHost(hostToRemove)
                        dismiss()
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                removalState.cancel()
            }
        } message: {
            Text("You can pair this Mac again anytime from Pair Device on the Mac.")
        }
    }

    @ViewBuilder
    private func reachSection(host: PairedHostRecord, reach: TailnetReach) -> some View {
        if reach == .ready || reach == .connected {
            let summary = TailnetReachSummary(reach: reach, hostName: host.hostName)
            KitSection(header: "Reach") {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "point.3.connected.trianglepath.dotted", tint: .green),
                    title: summary.word,
                    subtitle: summary.line
                ) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(KitTint.green.color)
                        .accessibilityLabel(summary.word)
                }
            }
        } else if TailnetJoinCard(reach: reach, hostName: host.hostName, isStalled: false) != nil {
            VStack(alignment: .leading, spacing: 8) {
                KitSectionHeader(title: "Reach")
                TailnetJoinCardView(
                    store: store,
                    reach: reach,
                    hostName: host.hostName,
                    retryHost: host,
                    onUpgrade: onOpenUpgrade,
                    onOpenSignIn: onOpenTailnetSignIn
                )
            }
        }
    }

    private func routesSection(_ routes: [MacRouteStatusRow]) -> some View {
        KitSection(header: "Routes") {
            if routes.isEmpty {
                KitRow(title: "No saved routes.")
            } else {
                ForEach(routes) { row in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: row.systemImage, tint: row.tint),
                        title: row.title,
                        verbatimSubtitle: row.address
                    ) {
                        Text(row.stateWord)
                            .font(.subheadline)
                            .foregroundStyle(palette.textSecondary.color)
                            .lineLimit(1)
                    }
                }
            }
        }
    }

    private func detailsSection(host: PairedHostRecord) -> some View {
        KitSection(header: "Details") {
            KitRow(
                glyph: KitRowGlyph(systemImage: selectedKind.systemImage, tint: .blue),
                title: "Mac Kind"
            ) {
                Picker("Mac Kind", selection: $selectedKind) {
                    ForEach(MacDeviceKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .labelsHidden()
                .onChange(of: selectedKind) { _, nextKind in
                    MacDeviceKind.save(nextKind, for: host)
                }
            }
            KitRow(
                glyph: KitRowGlyph(systemImage: "sun.max.fill", tint: .orange),
                title: "Wake-on-LAN"
            ) {
                Text(host.parsedWakeMACAddresses.isEmpty ? "Not Saved" : "Ready")
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
                    .lineLimit(1)
            }
            if !store.deviceGroups.isEmpty {
                KitRow(
                    glyph: KitRowGlyph(systemImage: "square.stack.3d.up.fill", tint: .indigo),
                    title: "Device Group"
                ) {
                    Picker(
                        "Device Group",
                        selection: Binding(
                            get: { host.groupID ?? "" },
                            set: { nextID in
                                _ = MacDetailsModel.handleGroupSelection(nextID, for: host, in: store) { reason in
                                    dismiss()
                                    onOpenUpgrade(reason)
                                }
                            }
                        )
                    ) {
                        Text("Ungrouped").tag("")
                        ForEach(store.deviceGroups) { group in
                            Text(verbatim: group.name).tag(group.id)
                        }
                    }
                    .labelsHidden()
                }
            }
        }
    }

    private func actionsSection(host: PairedHostRecord) -> some View {
        KitCard {
            KitActionRow(title: "Connect") {
                dismiss()
                if let onConnect {
                    onConnect()
                } else {
                    Task { try? await store.connect(to: host) }
                }
            }
            KitActionRow(title: "Wake Mac") {
                dismiss()
                Task { _ = await store.wakeHost(host) }
            }
            KitActionRow(title: "Connection Check") {
                dismiss()
                onOpenConnectionCheck()
            }
            if let cfHostname = host.cloudflareNamedHostname {
                KitActionRow(title: "Cloudflare Access") {
                    dismiss()
                    onOpenCloudflareAuth(cfHostname)
                }
            }
        }
    }

    private func removeSection(host: PairedHostRecord) -> some View {
        KitCard {
            KitActionRow(title: "Remove Mac", role: .destructive) {
                removalState.requestRemoval(of: host)
            }
        }
    }
}
