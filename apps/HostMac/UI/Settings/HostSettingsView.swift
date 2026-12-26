import SwiftUI

private let palette = KitPalette.standard

struct HostSettingsRoute: Equatable {
    var pane: HostSettingsPane
    var isPairDevicePresented = false
    var shown: HostFunction?

    static let remoteAccess = HostSettingsRoute(pane: .remoteAccess)
    static let pairDevice = HostSettingsRoute(pane: .devices, isPairDevicePresented: true)

    init(pane: HostSettingsPane, isPairDevicePresented: Bool = false) {
        self.pane = pane
        self.isPairDevicePresented = isPairDevicePresented
    }

    init(_ function: HostFunction) {
        pane = function.pane
        shown = function
    }
}

struct HostSettingsView: View {
    static let windowID = "settings"

    let controller: HostSessionController
    let lifecycleStore: HostAppLifecycleStore
    @Binding var route: HostSettingsRoute
    @State private var query = ""

    var body: some View {
        Group {
            if controller.sharing.wish == .notSet {
                HostSetupView(
                    controller: controller,
                    lifecycleStore: lifecycleStore,
                    canRegister: HostAppBootstrap.isOnWritableVolume(),
                    route: $route
                )
            } else {
                settings
            }
        }
        .environment(\.shownHostFunction, $route.shown)
        .frame(minWidth: 820, minHeight: 560)
    }

    private var settings: some View {
        NavigationSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    HostConnectStatusView(
                        controller: controller,
                        lifecycleStore: lifecycleStore,
                        stepsOnThisScreen: route.pane.connectSteps,
                        openRoute: { route = $0 }
                    )
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                    KitSearchField(prompt: "Search Settings", text: $query)
                        .padding(.bottom, 8)
                    switch HostSettingsPane.search(query, among: functions) {
                    case let .panes(panes):
                        paneRows(panes)
                    case let .found(panes, found):
                        paneRows(panes)
                        ForEach(found) { function in
                            FunctionResultRow(function: function) { route = HostSettingsRoute(function) }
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
        .toolbar(removing: .sidebarToggle)
        .sheet(
            isPresented: $route.isPairDevicePresented,
            onDismiss: {
                Task { await controller.pairDeviceDidClose() }
            },
            content: {
                PairDeviceSheet(controller: controller)
                    .presentationPreventsAppTermination(false)
            }
        )
        .task {
            controller.recheckGestureShortcuts()
        }
    }

    private var functions: [HostFunction] {
        HostFunction.offered(alerts: controller.alerts.services.sender.route)
    }

    private func paneRows(_ panes: [HostSettingsPane]) -> some View {
        ForEach(panes) { pane in
            PaneRow(pane: pane, isSelected: pane == route.pane) {
                route = HostSettingsRoute(pane: pane)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        switch route.pane {
        case .remoteAccess:
            RemoteAccessPane(controller: controller)
        case .devices:
            DevicesPane(controller: controller) { route.isPairDevicePresented = true }
        case .approvals:
            ApprovalsPane(controller: controller)
        case .general:
            GeneralPane(lifecycleStore: lifecycleStore)
        case .permissions:
            PermissionsPane(controller: controller)
        }
    }
}

private struct FunctionResultRow: View {
    let function: HostFunction
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: KitMetrics.tileGap) {
                KitGlyphTile(systemImage: function.pane.systemImage, tint: function.pane.tint, size: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(function.title)
                        .foregroundStyle(palette.textPrimary.color)
                    Text(function.pane.title)
                        .font(.subheadline)
                        .foregroundStyle(palette.textSecondary.color)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("host.function.\(function.id)")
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
