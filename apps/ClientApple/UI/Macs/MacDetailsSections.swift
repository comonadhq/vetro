import SwiftUI
import TransportCore

private let palette = KitPalette.standard

extension MacDetailsPage {
    static func signIn(to host: PairedHostRecord) -> Self? {
        host.cloudflareNamedHostname.map { .cloudflareSignIn(hostname: $0) }
    }
}

struct MacDetailsPageView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let page: MacDetailsPage
    var onBack: (() -> Void)?

    var body: some View {
        switch page {
        case .connectionCheck:
            ConnectionCheckSheetView(store: store, host: host, onBack: onBack)
        case let .cloudflareSignIn(hostname):
            CloudflareAuthSheetView(store: store, hostname: hostname, onCredentialsUpdated: {}, onBack: onBack)
        case .awayAccess:
            AwayAccessPageView(store: store, host: host, onBack: onBack)
        #if VETRO_WORD_LINE
            case .microphone:
                MicrophonePageView(store: store, host: host, onBack: onBack)
        #endif
        }
    }
}

struct MacDetailsSections: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    var hasTwoColumns = false
    var isPageOpen = false
    @Binding var removal: MacRemovalConfirmationState
    var isAskingForAccount: Binding<Bool> = .constant(false)
    let onOpenTailnetSignIn: (TailnetSignInSheet) -> Void
    let onOpenPage: (MacDetailsPage) -> Void
    var onLeave: () -> Void = {}

    @State private var isSignedInToCloudflare: Bool?

    var body: some View {
        let columns = hasTwoColumns
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: KitMetrics.sectionSpacing))
        columns {
            VStack(alignment: .leading, spacing: KitMetrics.sectionSpacing) {
                reachSection
                routesSection
                connectionSection
            }
            VStack(alignment: .leading, spacing: KitMetrics.sectionSpacing) {
                detailsSection
                MacStartSection(store: store, host: host)
                removeSection
            }
        }
        .task(id: isPageOpen) {
            isSignedInToCloudflare = await store.isSignedInToCloudflare(of: host)
        }
    }

    @ViewBuilder
    private var reachSection: some View {
        let reach = store.tailnetReach(for: host)
        if store.awayStep(of: host) == .setUpMac {
            KitSection(header: "Reach") {
                KitRow(glyph: KitRowGlyph(systemImage: "wifi", tint: .blue), title: "On the same Wi-Fi") {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(KitTint.green.color)
                        .accessibilityLabel(Text("Ready"))
                }
                .accessibilityElement(children: .combine)
                KitRow(
                    glyph: KitRowGlyph(systemImage: "point.3.connected.trianglepath.dotted", tint: .gray),
                    title: "From anywhere else"
                ) {
                    Text("Not set up").foregroundStyle(palette.textSecondary.color)
                }
                .accessibilityElement(children: .combine)
                KitActionRow(title: "Set Up") { onOpenPage(.awayAccess) }
                    .accessibilityIdentifier("details.setUpAway")
            }
        } else if let row = MacReachRow(reach: reach, state: store.macState(of: host), hostName: host.hostName) {
            KitSection(header: "Reach") {
                KitRow(
                    glyph: KitRowGlyph(
                        systemImage: "point.3.connected.trianglepath.dotted",
                        tint: row.isReady ? .green : .teal
                    ),
                    title: row.title,
                    subtitle: row.line
                ) {
                    if row.isReady {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(KitTint.green.color)
                            .accessibilityLabel(row.title)
                    }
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
                    onOpenSignIn: onOpenTailnetSignIn,
                    isAsking: isAskingForAccount
                )
            }
        }
    }

    private var routesSection: some View {
        let routes = MacDetailsModel.routeRows(for: host, in: store)
        return KitSection(header: "Routes") {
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

    private var detailsSection: some View {
        KitSection(header: "Details") {
            iconRow
            if store.offersDeviceGroups {
                groupRow
            }
        }
    }

    private var iconRow: some View {
        let hasImage = store.firstScreen.macIcons.images[host.publicKeyHex] != nil
        return KitRow(
            glyph: store.macGlyph(for: host),
            title: VetroFunction.macKind.title,
            subtitle: hasImage
                ? "System shows the image from macOS. Widgets use symbols."
                : "With two or more Macs, the widget shows this symbol."
        ) {
            Picker(selection: Binding(
                get: { hasImage ? store.chosenIcon(of: host) : store.icon(of: host) },
                set: { store.changeIcon(of: host, to: $0) }
            )) {
                if hasImage {
                    Text("System").tag(MacDeviceKind?.none)
                }
                ForEach(MacDeviceKind.allCases) { kind in
                    Text(kind.title).tag(Optional(kind))
                }
            } label: {
                Text(VetroFunction.macKind.title)
            }
            .labelsHidden()
        }
        .home(.macKind)
    }

    private var groupRow: some View {
        let function = VetroFunction.deviceGroupOfMac
        let block = store.block(of: function)
        return KitRow(
            glyph: function.glyph,
            title: function.title,
            verbatimSubtitle: block.map { function.line(blockedBy: $0) }
        ) {
            if block == nil {
                groupPicker
            }
        }
        .environment(\.isKitRowDimmed, block != nil)
        .home(.deviceGroupOfMac)
    }

    private var groupPicker: some View {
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

    private var connectionSection: some View {
        KitCard {
            FunctionRow(.connectionCheck) { onOpenPage(.connectionCheck) }
            if let signIn = MacDetailsPage.signIn(to: host) {
                FunctionRow(
                    .cloudflareSignIn,
                    value: isSignedInToCloudflare.map { $0 ? "Signed in" : "Signed out" }
                ) { onOpenPage(signIn) }
            }
            if store.canWakeMacs {
                FunctionRow(.wakeMac, block: store.block(of: .wakeMac, mac: host), opensPage: false) {
                    onLeave()
                    Task { _ = await store.wakeHost(host) }
                }
            }
        }
    }

    private var removeSection: some View {
        KitCard {
            KitActionRow(title: VetroFunction.removeMac.title, role: .destructive) {
                removal.requestRemoval(of: host)
            }
            .home(.removeMac)
            .confirmationDialog(
                "Remove \(removal.pendingHost?.hostName ?? host.hostName)?",
                isPresented: Binding(
                    get: { removal.pendingHost != nil && !store.faceIDLockController.shouldBlockVideoFrames },
                    set: { presented in
                        if !presented {
                            removal.cancel()
                        }
                    }
                ),
                titleVisibility: .visible
            ) {
                Button("Remove Mac", role: .destructive) {
                    if let hostToRemove = removal.takePendingHost() {
                        Task {
                            await store.removeHost(hostToRemove)
                            onLeave()
                        }
                    }
                }
                Button("Cancel", role: .cancel) {
                    removal.cancel()
                }
            } message: {
                Text("You can pair this Mac again anytime from Pair Device on the Mac.")
            }
        }
    }
}
