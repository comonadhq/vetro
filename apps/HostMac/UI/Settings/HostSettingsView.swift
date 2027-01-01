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
        settings
            .environment(\.shownHostFunction, $route.shown)
            .frame(minWidth: 820, minHeight: 560)
            .tint(KitTint.blue.color)
            .modifier(VetroOptics())
    }

    private var settings: some View {
        NavigationSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    HostConnectStatusView(
                        controller: controller,
                        lifecycleStore: lifecycleStore,
                        stepsOnThisScreen: route.pane.connectSteps,
                        explainsStepsHere: route.pane.explainsConnectSteps,
                        openRoute: { route = $0 }
                    )
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                    KitSearchField(prompt: "Search Settings", text: $query)
                        .padding(.bottom, 8)
                    switch HostSettingsPane.search(query, leavingOut: controller.missingFunctions) {
                    case let .panes(panes):
                        paneRows(panes)
                    case let .found(panes, functions):
                        paneRows(panes)
                        ForEach(functions) { function in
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
        .onChange(of: route.isPairDevicePresented, initial: true) { _, isPresented in
            if isPresented, controller.setupOwnsPairing {
                route.isPairDevicePresented = false
                controller.sharing.setup.services.showWindow()
            }
        }
        .sheet(
            isPresented: Binding(
                get: { route.isPairDevicePresented && !controller.setupOwnsPairing },
                set: { route.isPairDevicePresented = $0 }
            ),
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
        case .ask:
            AskPane(controller: controller)
        case .approvals:
            ApprovalsPane(controller: controller)
        case .general:
            GeneralPane(lifecycleStore: lifecycleStore, controller: controller)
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
                in: .rect(cornerRadius: KitRadius.inner, style: .continuous)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
