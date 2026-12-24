import SwiftUI
import TransportCore

private let palette = KitPalette.standard

private enum MacDetailsPage {
    case connectionCheck
    case cloudflareSignIn(hostname: String)
}

struct MacDetailsSheetView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedKind: MacDeviceKind
    @State private var removalState = MacRemovalConfirmationState()
    @State private var openPage: MacDetailsPage?
    @State private var isSignedInToCloudflare: Bool?

    init(
        store: WorkspaceStore,
        host: PairedHostRecord,
        onOpenTailnetSignIn: @escaping (TailnetSignInSheet) -> Void = { _ in }
    ) {
        self.store = store
        self.host = host
        self.onOpenTailnetSignIn = onOpenTailnetSignIn
        _selectedKind = State(initialValue: MacDeviceKind.resolve(for: host))
    }

    private var currentHost: PairedHostRecord {
        store.pairedHosts.first { $0.publicKeyHex == host.publicKeyHex } ?? host
    }

    var body: some View {
        switch openPage {
        case nil:
            details
        case .connectionCheck:
            ConnectionCheckSheetView(store: store, host: currentHost, onBack: { openPage = nil })
        case let .cloudflareSignIn(hostname):
            CloudflareAuthSheetView(
                store: store,
                hostname: hostname,
                onCredentialsUpdated: {},
                onBack: { openPage = nil }
            )
        }
    }

    private var details: some View {
        let activeHost = currentHost
        let reach = store.tailnetReach(for: activeHost)
        let routes = MacDetailsModel.routeRows(for: activeHost, in: store)

        return KitSheet(
            verbatimTitle: activeHost.hostName,
            onClose: { dismiss() },
            content: {
                KitScrollPage {
                    reachSection(host: activeHost, reach: reach)
                    routesSection(routes)
                    connectionSection(host: activeHost)
                    detailsSection(host: activeHost)
                    removeSection(host: activeHost)
                }
            }
        )
        .task {
            isSignedInToCloudflare = await store.isSignedInToCloudflare(of: activeHost)
        }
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
                                Task { await store.assignHost(host, toGroupID: nextID.isEmpty ? nil : nextID) }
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

    private func connectionSection(host: PairedHostRecord) -> some View {
        KitCard {
            KitLinkRow(
                glyph: KitRowGlyph(systemImage: "waveform.path.ecg", tint: .green),
                title: "Connection Check",
                sentence: "Tests each way to this Mac and connects with one."
            ) { openPage = .connectionCheck }
            if let hostname = host.cloudflareNamedHostname {
                KitLinkRow(
                    glyph: KitRowGlyph(systemImage: "person.badge.key.fill", tint: .orange),
                    title: "Cloudflare Sign-In",
                    sentence: "Signs this device in to the address of this Mac.",
                    value: isSignedInToCloudflare.map { $0 ? "Signed in" : "Signed out" }
                ) { openPage = .cloudflareSignIn(hostname: hostname) }
            }
            KitRow(
                glyph: KitRowGlyph(systemImage: "sun.max.fill", tint: .orange),
                title: "Wake Mac",
                subtitle: store.hasSession(with: host) ? "This Mac is awake." : "Wakes this Mac on the same network.",
                action: {
                    dismiss()
                    Task { _ = await store.wakeHost(host) }
                }
            )
            .disabled(store.hasSession(with: host))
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
