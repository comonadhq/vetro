import SwiftUI

private let palette = KitPalette.standard

struct HostSettingsView: View {
    static let windowID = "settings"

    let controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore
    @State private var selection: HostSettingsPane
    @State private var query = ""

    init(
        controller: HostSessionController,
        lifecycleStore: HostAppLifecycleStore,
        initialPane: HostSettingsPane = .remoteAccess
    ) {
        self.controller = controller
        self.lifecycleStore = lifecycleStore
        _selection = State(initialValue: initialPane)
    }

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
                            PaneRow(pane: pane, isSelected: pane == selection) {
                                selection = pane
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
                .navigationTitle(selection.title)
        }
        .frame(minWidth: 820, minHeight: 560)
    }

    @ViewBuilder private var detail: some View {
        switch selection {
        case .remoteAccess:
            RemoteAccessPane(controller: controller)
        case .devices:
            DevicesPane(controller: controller)
        case .general:
            GeneralPane(lifecycleStore: lifecycleStore)
        case .permissions:
            PermissionsPane()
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
                Text(hostingLine)
                    .font(.subheadline)
                    .foregroundStyle(palette.textSecondary.color)
            }
        }
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
    }

    private var hostingLine: String {
        if let peerName = controller.activePeerName {
            return "Connected to \(peerName)"
        }
        return controller.isHosting ? "Hosting" : "Not hosting"
    }
}
