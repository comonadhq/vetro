import CoreProtocol
import SwiftUI

private let palette = KitPalette.standard

struct WorkspaceRootView: View {
    private static let workspaceCoordinateSpace = "WorkspaceLayoutSpace"

    let store: WorkspaceStore
    var foldObservationOverride: FoldObservation?
    var onMeasuredFramesChange: (@MainActor (WorkspaceMeasuredFrames) -> Void)?
    #if DEBUG
        var showPrivacySnapshotSentinel = false
    #endif
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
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
                if case let .connected(hostName, _, hostInputEnabled) = store.connectionState {
                    connectedWorkspace(
                        hostName: hostName,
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
                containerSize: proxy.size,
                hostName: hostName,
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
        .background(palette.canvas.color)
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
        containerSize: CGSize,
        hostName: String,
        hostInputEnabled: Bool
    ) -> some View {
        ZStack(alignment: .topLeading) {
            statusPillRow(
                hostName: hostName,
                hostInputEnabled: hostInputEnabled,
                height: min(32, layout.utilityStripFrame.height)
            )
            .background(measureRegionFrame { WorkspaceMeasuredFrames(utilityStripFrame: $0) })
            .frame(width: layout.utilityStripFrame.width, height: layout.utilityStripFrame.height)
            .offset(x: layout.utilityStripFrame.minX, y: layout.utilityStripFrame.minY)
            .zIndex(2)

            VideoDisplaySurfaceView(renderer: store.videoRenderer, cursorState: store.cursorState)
                .overlay {
                    IndirectPointerCaptureView(store: store)
                }
                .clipShape(.rect(cornerRadius: DeckMetrics.panelRadius, style: .continuous))
                .contentShape(Rectangle())
                .background(measureRegionFrame { WorkspaceMeasuredFrames(videoFrame: $0) })
                .frame(width: layout.videoFrame.width, height: layout.videoFrame.height)
                .offset(x: layout.videoFrame.minX, y: layout.videoFrame.minY)
                .zIndex(0)

            WorkspaceDeckView(
                store: store,
                pose: DeckPose(
                    workspacePose: layout.pose,
                    containerSize: containerSize,
                    isRegularInBothAxes: horizontalSizeClass == .regular && verticalSizeClass == .regular
                ),
                onOpenInputCheck: { showingInputCheck = true },
                onOpenConnectionCheck: activeHost.map { host in { connectionCheckHost = host } }
            )
            .background(measureRegionFrame { WorkspaceMeasuredFrames(controlsFrame: $0) })
            .frame(width: layout.controlsFrame.width, height: layout.controlsFrame.height)
            .offset(x: layout.controlsFrame.minX, y: layout.controlsFrame.minY)
            .zIndex(1)
        }
    }

    private var activeHost: PairedHostRecord? {
        guard let activeKey = store.activeConnectedHostPublicKeyHex else {
            return nil
        }
        return store.pairedHosts.first { $0.publicKeyHex == activeKey }
    }
}

private extension WorkspaceRootView {
    func statusPillRow(hostName: String, hostInputEnabled: Bool, height: CGFloat) -> some View {
        let badge: WorkspaceAccessBadge? = if store.activeHostAccessLevel == .readOnlyDueToTierLimit {
            .readOnly
        } else if !hostInputEnabled {
            .viewOnly
        } else {
            nil
        }
        return HStack(spacing: 0) {
            Spacer(minLength: 0)
            WorkspaceStatusPill(
                hostName: hostName,
                route: store.activeTransportRoute,
                badge: badge,
                height: height,
                onReadOnlyTap: { store.upgradePromptReason = .readOnlyHost(hostName: hostName) }
            )
            Spacer(minLength: 0)
        }
    }

    func surfaceNoticeBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "display.trianglebadge.exclamationmark")
                .foregroundStyle(KitTint.orange.color)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Dismiss") {
                store.dismissSurfaceNotice()
            }
            .buttonStyle(.plain)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(palette.textPrimary.color)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
        .padding(.horizontal, 12)
        .padding(.top, 6)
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
