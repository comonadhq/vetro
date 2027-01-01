import SwiftUI

struct MacDetailsPageView: View {
    let store: WorkspaceStore
    let host: PairedHostRecord
    let page: MacDetailsPage
    let onOpenPage: (MacDetailsPage) -> Void
    var onBack: (() -> Void)?

    var body: some View {
        switch page {
        case let .cloudflareSignIn(hostname):
            CloudflareAuthSheetView(store: store, hostname: hostname, onCredentialsUpdated: {}, onBack: onBack)
        case .awayAccess, .awaySignIn:
            AwayAccessPageView(
                store: store,
                host: host,
                signsIn: page == .awaySignIn,
                onSignIn: { onOpenPage(.awaySignIn) },
                onBack: onBack
            )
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

    var body: some View {
        let columns = hasTwoColumns
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: KitMetrics.sectionSpacing))
        columns {
            VStack(alignment: .leading, spacing: KitMetrics.sectionSpacing) {
                WaysSection(
                    store: store,
                    host: host,
                    isPageOpen: isPageOpen,
                    isAskingForAccount: isAskingForAccount,
                    onOpenTailnetSignIn: onOpenTailnetSignIn,
                    onOpenPage: onOpenPage,
                    onLeave: onLeave
                )
                wakeSection
            }
            VStack(alignment: .leading, spacing: KitMetrics.sectionSpacing) {
                detailsSection
                MacStartSection(store: store, host: host)
                removeSection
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

    @ViewBuilder
    private var wakeSection: some View {
        if store.canWakeMacs {
            KitCard {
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
