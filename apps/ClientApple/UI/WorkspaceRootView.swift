import CoreProtocol
import SwiftUI

struct WorkspaceRootView: View {
    private static let workspaceCoordinateSpace = "WorkspaceLayoutSpace"

    let store: WorkspaceStore
    var foldObservationOverride: FoldObservation?
    var onMeasuredFramesChange: (@MainActor (WorkspaceMeasuredFrames) -> Void)?
    #if DEBUG
        var showPrivacySnapshotSentinel = false
    #endif
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.displayScale) private var displayScale
    @State private var showingPairingSheet = false
    @State private var showingInputCheck = false
    @State private var showingGroupManager = false
    @State private var connectionCheckHost: PairedHostRecord?
    @State private var cloudflareAuthHostname: String?
    @State private var observedHingePosture: DeviceHingePosture = .unavailable
    @State private var observedHingeAngleDegrees: Double?

    private var isAnyModalPresented: Bool {
        showingPairingSheet
            || showingInputCheck
            || showingGroupManager
            || store.tailnetSignInSheet != nil
            || store.displayFocusState.isDisplayFocusSheetPresented
            || connectionCheckHost != nil
            || cloudflareAuthHostname != nil
            || store.upgradePromptReason != nil
    }

    private var activeDisplays: [DisplayDescriptor] {
        if case let .connected(_, displays, _) = store.connectionState {
            return displays
        }
        return []
    }

    var body: some View {
        ZStack {
            Group {
                if case let .connected(hostName, displays, hostInputEnabled) = store.connectionState {
                    connectedWorkspace(
                        hostName: hostName,
                        displays: displays,
                        hostInputEnabled: hostInputEnabled
                    )
                } else {
                    WorkspaceLobbyView(
                        store: store,
                        onOpenInputCheck: { showingInputCheck = true },
                        onOpenPairing: { showingPairingSheet = true },
                        onOpenGroupManager: { showingGroupManager = true },
                        onOpenConnectionCheck: { connectionCheckHost = $0 },
                        onOpenCloudflareAuth: { cloudflareAuthHostname = $0 },
                        onOpenUpgrade: { store.upgradePromptReason = $0 },
                        onOpenTailnetSignIn: { store.tailnetSignInSheet = $0 }
                    )
                }
            }

            #if DEBUG
                if showPrivacySnapshotSentinel {
                    Color(red: 1, green: 0, blue: 0)
                        .ignoresSafeArea()
                        .accessibilityIdentifier("vetro.privacySnapshotSentinel")
                }
            #endif

            if store.failoverStatus.isVisibleBanner, !store.faceIDLockController.shouldBlockVideoFrames {
                VStack {
                    FailoverStatusBannerView(store: store)
                    Spacer()
                }
                .zIndex(5)
            } else if let notice = store.displayFocusState.surfaceNoticeBanner,
                      store.connectionState.isConnected,
                      !store.faceIDLockController.shouldBlockVideoFrames {
                VStack {
                    surfaceNoticeBanner(notice)
                    Spacer()
                }
                .zIndex(5)
            }

            if store.faceIDLockController.shouldBlockVideoFrames {
                PrivacyLockOverlayView(store: store)
            }
        }
        .sheet(isPresented: $showingPairingSheet) {
            PairingSheetView(store: store)
        }
        .sheet(isPresented: $showingInputCheck) {
            InputCheckSheetView(store: store)
        }
        .sheet(isPresented: $showingGroupManager) {
            DeviceGroupManagerSheetView(store: store)
        }
        .sheet(
            isPresented: Binding(
                get: { store.displayFocusState.isDisplayFocusSheetPresented },
                set: { store.displayFocusState.isDisplayFocusSheetPresented = $0 }
            )
        ) {
            DisplayFocusSheetView(store: store, displays: activeDisplays)
        }
        .sheet(item: $connectionCheckHost) { host in
            ConnectionCheckSheetView(
                store: store,
                host: host,
                onUpgrade: { store.upgradePromptReason = $0 }
            )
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
                CloudflareAuthSheetView(store: store, hostname: hostname) {}
            }
        }
        .sheet(
            isPresented: Binding(
                get: { store.tailnetSignInSheet != nil },
                set: { presented in
                    if !presented {
                        store.tailnetSignInSheet = nil
                    }
                }
            )
        ) {
            TailnetSignInSheetView(store: store, hasStarted: store.tailnetSignInSheet == .renew)
        }
        .sheet(
            isPresented: Binding(
                get: { store.upgradePromptReason != nil },
                set: { presented in
                    if !presented {
                        store.upgradePromptReason = nil
                    }
                }
            )
        ) {
            if let reason = store.upgradePromptReason {
                PersonalUpgradeSheetView(store: store, reason: reason)
            }
        }
        .onChange(of: isAnyModalPresented) { _, modalPresented in
            Task {
                await store.setModalPresented(modalPresented)
            }
        }
        .task {
            await store.startDiscoveryAndLoad()
        }
    }

    private func connectedWorkspace(
        hostName: String,
        displays: [DisplayDescriptor],
        hostInputEnabled: Bool
    ) -> some View {
        GeometryReader { proxy in
            let liveObservation = FoldObservation(
                hingePosture: observedHingePosture,
                hingeAngleDegrees: observedHingeAngleDegrees,
                divisionRegion: FoldGeometryAdapter.activeDivisionRegion(in: proxy)
            )
            let snapshot = FoldGeometrySnapshot(
                containerSize: proxy.size,
                observation: foldObservationOverride ?? liveObservation,
                horizontalSizeClass: horizontalSizeClass
            )
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            workspaceRegions(
                layout: layout,
                hostName: hostName,
                displays: displays,
                hostInputEnabled: hostInputEnabled
            )
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
            .coordinateSpace(name: Self.workspaceCoordinateSpace)
            .onAppear {
                store.updateViewportPixels(size: proxy.size, scale: displayScale)
            }
            .onChange(of: proxy.size) { _, newSize in
                store.updateViewportPixels(size: newSize, scale: displayScale)
            }
            .onPreferenceChange(WorkspaceRegionFramesKey.self) { frames in
                onMeasuredFramesChange?(frames)
            }
        }
        .modifier(
            HingeStateObserverModifier { posture, angle in
                observedHingePosture = posture
                observedHingeAngleDegrees = angle
            }
        )
        .background(Color(.systemBackground))
        .background(
            PhysicalKeyboardCaptureView(
                store: store,
                shouldCaptureFocus: store.isSceneActive
                    && !isAnyModalPresented
                    && !store.faceIDLockController.shouldBlockVideoFrames
            )
            .frame(width: 0, height: 0)
        )
    }

    private func workspaceRegions(
        layout: WorkspaceLayoutRects,
        hostName: String,
        displays: [DisplayDescriptor],
        hostInputEnabled: Bool
    ) -> some View {
        ZStack(alignment: .topLeading) {
            workspaceUtilityStrip(
                hostName: hostName,
                displays: displays,
                hostInputEnabled: hostInputEnabled,
                isCompact: layout.pose.isCompactControls
            )
            .background(measureRegionFrame { WorkspaceMeasuredFrames(utilityStripFrame: $0) })
            .frame(width: layout.utilityStripFrame.width, height: layout.utilityStripFrame.height)
            .offset(x: layout.utilityStripFrame.minX, y: layout.utilityStripFrame.minY)
            .zIndex(2)

            VideoDisplaySurfaceView(renderer: store.videoRenderer, cursorState: store.cursorState)
                .overlay {
                    IndirectPointerCaptureView(store: store)
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
                .background(measureRegionFrame { WorkspaceMeasuredFrames(videoFrame: $0) })
                .frame(width: layout.videoFrame.width, height: layout.videoFrame.height)
                .offset(x: layout.videoFrame.minX, y: layout.videoFrame.minY)
                .zIndex(0)

            Group {
                if store.inputMode == .trackpad {
                    TrackpadSurfaceView(store: store)
                } else {
                    MacKeyboardView(store: store)
                }
            }
            .background(measureRegionFrame { WorkspaceMeasuredFrames(controlsFrame: $0) })
            .frame(width: layout.controlsFrame.width, height: layout.controlsFrame.height)
            .offset(x: layout.controlsFrame.minX, y: layout.controlsFrame.minY)
            .zIndex(1)
        }
    }

    private func workspaceUtilityStrip(
        hostName: String,
        displays _: [DisplayDescriptor],
        hostInputEnabled: Bool,
        isCompact: Bool
    ) -> some View {
        TailnetActionScope(
            store: store,
            retryHost: nil,
            onUpgrade: { store.upgradePromptReason = .remoteTransport },
            onOpenSignIn: { store.tailnetSignInSheet = $0 },
            content: { perform in
                utilityStripControls(
                    hostName: hostName,
                    hostInputEnabled: hostInputEnabled,
                    isCompact: isCompact,
                    performTailnetAction: perform
                )
            }
        )
        .accessibilityIdentifier("workspace.utilityStrip")
    }
}

private extension WorkspaceRootView {
    func utilityStripControls(
        hostName: String,
        hostInputEnabled: Bool,
        isCompact: Bool,
        performTailnetAction: @escaping (TailnetJoinAction) -> Void
    ) -> some View {
        HStack(spacing: isCompact ? 2 : 8) {
            hostStatusHeader(hostName: hostName, hostInputEnabled: hostInputEnabled, isCompact: isCompact)
            Spacer(minLength: 2)
            if !isCompact {
                if let action = store.workspaceSignInAction {
                    tailnetSignInButton(action, perform: performTailnetAction)
                }
                displayFocusTriggerButton
            }
            ZoomScaleControlView(
                zoomScale: store.cursorState.zoomScale,
                viewportCenter: store.cursorState.activeViewportCenter,
                isCompact: isCompact,
                onZoomScaleChange: { store.setZoomScale($0, centeredAt: $1) }
            )
            Button {
                store.inputMode = store.inputMode == .trackpad ? .macKeyboard : .trackpad
            } label: {
                Image(systemName: store.inputMode == .trackpad ? "keyboard" : "hand.tap")
            }
            .buttonStyle(.bordered)
            .controlSize(isCompact ? .small : .regular)
            if isCompact {
                compactToolsMenu(signInAction: store.workspaceSignInAction, performTailnetAction: performTailnetAction)
            } else {
                Button {
                    showingInputCheck = true
                } label: {
                    Image(systemName: "checkmark.shield")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
            }
            Button("Done", role: .destructive) {
                Task { await store.disconnect(reason: "user disconnected") }
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(isCompact ? .small : .regular)
        }
    }

    var displayFocusTriggerButton: some View {
        Button {
            store.displayFocusState.isDisplayFocusSheetPresented = true
        } label: {
            Image(systemName: store.focusedWindowInfo != nil ? "macwindow" : "display.2")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("workspace.displayFocusButton")
    }

    func tailnetSignInButton(
        _ action: TailnetJoinAction,
        perform: @escaping (TailnetJoinAction) -> Void
    ) -> some View {
        Button {
            perform(action)
        } label: {
            Label(action.title, systemImage: "point.3.connected.trianglepath.dotted")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.regular)
        .accessibilityIdentifier("workspace.tailnetSignInButton")
    }

    func compactToolsMenu(
        signInAction: TailnetJoinAction?,
        performTailnetAction: @escaping (TailnetJoinAction) -> Void
    ) -> some View {
        Menu {
            if let signInAction {
                Button {
                    performTailnetAction(signInAction)
                } label: {
                    Label(signInAction.title, systemImage: "point.3.connected.trianglepath.dotted")
                }
            }
            Button {
                store.displayFocusState.isDisplayFocusSheetPresented = true
            } label: {
                Label("Display & Focus", systemImage: "display.2")
            }
            Button {
                showingInputCheck = true
            } label: {
                Label("Input Check", systemImage: "checkmark.shield")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityIdentifier("workspace.displayFocusButton")
    }

    func surfaceNoticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption.weight(.medium))
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Dismiss") {
                store.dismissSurfaceNotice()
            }
            .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    func hostStatusHeader(
        hostName: String,
        hostInputEnabled: Bool,
        isCompact: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Button {
                if let activeKey = store.activeConnectedHostPublicKeyHex,
                   let activeHost = store.pairedHosts.first(where: { $0.publicKeyHex == activeKey }) {
                    connectionCheckHost = activeHost
                }
            } label: {
                Text(hostName)
                    .font(isCompact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(.plain)
            if store.activeHostAccessLevel == .readOnlyDueToTierLimit {
                Button("Read-Only") {
                    store.upgradePromptReason = .readOnlyHost(hostName: hostName)
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.orange)
                .buttonStyle(.plain)
            } else if !hostInputEnabled {
                Text("View-Only")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
            } else if case .tailnet = store.activeTransportRoute {
                Text("Tailscale")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else if case .cloudflareNamedTunnel = store.activeTransportRoute {
                Text("Cloudflare")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else if case .cloudflareQuickTunnel = store.activeTransportRoute {
                Text("Quick Tunnel")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    func measureRegionFrame(
        _ build: @escaping (CGRect) -> WorkspaceMeasuredFrames
    ) -> some View {
        GeometryReader { regionProxy in
            Color.clear.preference(
                key: WorkspaceRegionFramesKey.self,
                value: build(regionProxy.frame(in: .named(Self.workspaceCoordinateSpace)))
            )
        }
    }
}
