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
                    MacStartSection(store: store, host: activeHost)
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
                KitRow(title: "This Mac has no saved address. Pair it again.")
            } else {
                ForEach(routes) { row in
                    KitRow(
                        glyph: KitRowGlyph(systemImage: row.systemImage, tint: row.tint),
                        title: row.title,
                        verbatimSubtitle: row.address
                    ) {
                        VStack(alignment: .trailing) {
                            Text(row.stateWord)
                                .font(.subheadline)
                                .lineLimit(1)
                            if let added = row.added {
                                Text(added)
                                    .font(.caption)
                                    .multilineTextAlignment(.trailing)
                            }
                        }
                        .foregroundStyle(palette.textSecondary.color)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func detailsSection(host: PairedHostRecord) -> some View {
        KitSection(header: "Details") {
            KitRow(
                glyph: KitRowGlyph(systemImage: selectedKind.systemImage, tint: .blue),
                title: VetroFunction.macKind.title
            ) {
                Picker("Mac Icon", selection: $selectedKind) {
                    ForEach(MacDeviceKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .labelsHidden()
                .onChange(of: selectedKind) { _, nextKind in
                    MacDeviceKind.save(nextKind, for: host)
                }
            }
            .home(.macKind)
            groupRow(host: host)
        }
    }

    private func groupRow(host: PairedHostRecord) -> some View {
        let function = VetroFunction.deviceGroupOfMac
        let block = store.block(of: function)
        return KitRow(
            glyph: function.glyph,
            title: function.title,
            verbatimSubtitle: block.map { function.line(blockedBy: $0) }
        ) {
            if block == nil {
                groupPicker(host: host)
            }
        }
        .environment(\.isKitRowDimmed, block != nil)
        .home(.deviceGroupOfMac)
    }

    private func groupPicker(host: PairedHostRecord) -> some View {
        Picker(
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
        } label: {
            Text(VetroFunction.deviceGroupOfMac.title)
        }
        .labelsHidden()
    }

    private func connectionSection(host: PairedHostRecord) -> some View {
        KitCard {
            FunctionRow(.connectionCheck) { openPage = .connectionCheck }
            if let hostname = host.cloudflareNamedHostname {
                FunctionRow(
                    .cloudflareSignIn,
                    value: isSignedInToCloudflare.map { $0 ? "Signed in" : "Signed out" }
                ) { openPage = .cloudflareSignIn(hostname: hostname) }
            }
            FunctionRow(.wakeMac, block: store.block(of: .wakeMac, mac: host), opensPage: false) {
                dismiss()
                Task { _ = await store.wakeHost(host) }
            }
        }
    }

    private func removeSection(host: PairedHostRecord) -> some View {
        KitCard {
            KitActionRow(title: VetroFunction.removeMac.title, role: .destructive) {
                removalState.requestRemoval(of: host)
            }
            .home(.removeMac)
        }
    }
}
