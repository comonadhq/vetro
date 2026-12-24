import SwiftUI

private let palette = KitPalette.standard

struct HostSettingsRoute: Equatable {
    var pane: HostSettingsPane
    var isPairDevicePresented = false

    static let remoteAccess = HostSettingsRoute(pane: .remoteAccess)
    static let pairDevice = HostSettingsRoute(pane: .remoteAccess, isPairDevicePresented: true)
}

struct HostSettingsView: View {
    static let windowID = "settings"

    let controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore
    @Binding var route: HostSettingsRoute
    @State private var query = ""

    var body: some View {
        NavigationSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    KitSearchField(prompt: "Search Settings", text: $query)
                        .padding(.bottom, 8)
                    HostingStatusRow(controller: controller)
                        .padding(.bottom, 8)
                    switch HostSettingsPane.search(query) {
                    case let .panes(panes):
                        ForEach(panes) { pane in
                            PaneRow(pane: pane, isSelected: pane == route.pane) {
                                route.pane = pane
                            }
                        }
                    case let .noMatch(line):
                        Text(line)
                            .foregroundStyle(palette.textSecondary.color)
                            .padding(.horizontal, 8)
                    }
                }
                .padding(12)
            }
            .background(palette.canvas.color)
            .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            detail
                .navigationTitle(route.pane.title)
        }
        .frame(minWidth: 820, minHeight: 560)
        .sheet(
            isPresented: $route.isPairDevicePresented,
            onDismiss: { controller.dismissPairingOffer() },
            content: { PairDeviceSheet(controller: controller) }
        )
        .task {
            controller.recheckGestureShortcuts()
        }
    }

    @ViewBuilder private var detail: some View {
        switch route.pane {
        case .remoteAccess:
            RemoteAccessPane(controller: controller, isPairDevicePresented: $route.isPairDevicePresented)
        case .devices:
            DevicesPane(controller: controller)
        case .general:
            GeneralPane(lifecycleStore: lifecycleStore)
        case .permissions:
            PermissionsPane(controller: controller)
        }
    }
}

private struct PaneRow: View {
    let pane: HostSettingsPane
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: KitMetrics.tileGap) {
                KitGlyphTile(systemImage: pane.systemImage, tint: pane.tint, size: 22)
                Text(pane.title)
                    .foregroundStyle(palette.textPrimary.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                isSelected ? palette.card.color : .clear,
                in: .rect(cornerRadius: 8, style: .continuous)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct HostingStatusRow: View {
    let controller: HostSessionController

    var body: some View {
        HStack(spacing: KitMetrics.tileGap) {
            KitGlyphTile(
                systemImage: "desktopcomputer",
                tint: controller.isHosting ? .green : .gray,
                size: 30
            )
            VStack(alignment: .leading, spacing: 1) {
                Text(controller.hostDisplayName)
                    .font(.headline)
                    .foregroundStyle(palette.textPrimary.color)
                Text(controller.hostingStatusLine)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
    }
}

extension HostSessionController {
    var hostingStatusLine: String {
        if let peerName = activePeerName {
            return "Connected to \(peerName)"
        }
        return isHosting ? "Hosting" : "Not hosting"
    }
}
