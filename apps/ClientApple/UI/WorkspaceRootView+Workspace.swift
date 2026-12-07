import CoreProtocol
import SwiftUI
import UIKit

private let palette = KitPalette.standard

extension WorkspaceRootView {
    static let workspaceCoordinateSpace = "WorkspaceLayoutSpace"

    static func hardwareDeckToggle(
        isPad: Bool,
        isFullScreen: Bool,
        hasHardwareInput: Bool,
        store: WorkspaceStore,
        onSetShowDeck: @escaping @MainActor (Bool) -> Void
    ) -> DeckToggleAction? {
        guard isPad, hasHardwareInput else {
            return nil
        }
        if isFullScreen {
            return DeckToggleAction(title: "Show Keyboard", systemImage: "keyboard") {
                store.inputMode = .macKeyboard
                onSetShowDeck(true)
            }
        }
        return DeckToggleAction(title: "Hide Keyboard", systemImage: "keyboard.chevron.compact.down") {
            onSetShowDeck(false)
        }
    }

    func connectedWorkspace(
        hostName: String,
        hostInputEnabled: Bool
    ) -> some View {
        GeometryReader { proxy in
            workspaceGeometryContent(proxy: proxy, hostName: hostName, hostInputEnabled: hostInputEnabled)
        }
        .modifier(
            HingeStateObserverModifier { posture, angle in
                observedHingePosture = posture
                observedHingeAngleDegrees = angle
            }
        )
        .modifier(
            HardwareInputObserverModifier { hasHardwareInput in
                observedHardwareInput = hasHardwareInput
                if !hasHardwareInput {
                    showsDeckOverHardwareInput = false
                }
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

    private func workspaceGeometryContent(
        proxy: GeometryProxy,
        hostName: String,
        hostInputEnabled: Bool
    ) -> some View {
        let isPad = isPadOverride ?? (UIDevice.current.userInterfaceIdiom == .pad)
        let hasHardwareInput = hardwareInputOverride ?? observedHardwareInput
        let liveObservation = FoldObservation(
            hingePosture: observedHingePosture,
            hingeAngleDegrees: observedHingeAngleDegrees,
            divisionRegion: FoldGeometryAdapter.activeDivisionRegion(in: proxy)
        )
        let snapshot = FoldGeometrySnapshot(
            containerSize: proxy.size,
            observation: foldObservationOverride ?? liveObservation,
            horizontalSizeClass: horizontalSizeClass,
            isPad: isPad,
            hasHardwareInput: hasHardwareInput && !showsDeckOverHardwareInput
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        let deckToggle = Self.hardwareDeckToggle(
            isPad: isPad,
            isFullScreen: layout.pose == .fullScreen,
            hasHardwareInput: hasHardwareInput,
            store: store,
            onSetShowDeck: { showsDeckOverHardwareInput = $0 }
        )
        return workspaceRegions(
            layout: layout,
            containerSize: proxy.size,
            hostName: hostName,
            hostInputEnabled: hostInputEnabled,
            deckToggle: deckToggle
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

    func workspaceRegions(
        layout: WorkspaceLayoutRects,
        containerSize: CGSize,
        hostName: String,
        hostInputEnabled: Bool,
        deckToggle: DeckToggleAction?
    ) -> some View {
        ZStack(alignment: .topLeading) {
            VideoDisplaySurfaceView(renderer: store.videoRenderer, cursorState: store.cursorState)
                .overlay {
                    IndirectPointerCaptureView(store: store)
                }
                .clipShape(
                    .rect(
                        cornerRadius: layout.pose == .fullScreen ? 0 : DeckMetrics.panelRadius,
                        style: .continuous
                    )
                )
                .contentShape(Rectangle())
                .background(measureRegionFrame { WorkspaceMeasuredFrames(videoFrame: $0) })
                .frame(width: layout.videoFrame.width, height: layout.videoFrame.height)
                .offset(x: layout.videoFrame.minX, y: layout.videoFrame.minY)
                .zIndex(0)

            if layout.pose == .fullScreen {
                floatingFullScreenBar(
                    hostName: hostName,
                    hostInputEnabled: hostInputEnabled,
                    deckToggle: deckToggle
                )
                .frame(width: containerSize.width, height: containerSize.height, alignment: .topTrailing)
                .zIndex(2)
            } else {
                statusPillRow(
                    hostName: hostName,
                    hostInputEnabled: hostInputEnabled,
                    height: min(32, layout.utilityStripFrame.height)
                )
                .background(measureRegionFrame { WorkspaceMeasuredFrames(utilityStripFrame: $0) })
                .frame(width: layout.utilityStripFrame.width, height: layout.utilityStripFrame.height)
                .offset(x: layout.utilityStripFrame.minX, y: layout.utilityStripFrame.minY)
                .zIndex(2)

                WorkspaceDeckView(
                    store: store,
                    pose: DeckPose(
                        workspacePose: layout.pose,
                        containerSize: containerSize,
                        isRegularInBothAxes: horizontalSizeClass == .regular && verticalSizeClass == .regular
                    ),
                    onOpenInputCheck: { showingInputCheck = true },
                    onOpenConnectionCheck: activeHost.map { host in { connectionCheckHost = host } },
                    deckToggle: deckToggle
                )
                .background(measureRegionFrame { WorkspaceMeasuredFrames(controlsFrame: $0) })
                .frame(width: layout.controlsFrame.width, height: layout.controlsFrame.height)
                .offset(x: layout.controlsFrame.minX, y: layout.controlsFrame.minY)
                .zIndex(1)
            }
        }
    }

    func floatingFullScreenBar(
        hostName: String,
        hostInputEnabled: Bool,
        deckToggle: DeckToggleAction?
    ) -> some View {
        let badge = accessBadge(hostInputEnabled: hostInputEnabled)
        let menuActions: [DeckAction] = [
            .displayFocus,
            .inputCheck,
            .connectionCheck
        ]
            + (store.workspaceSignInAction != nil ? [.signIn] : [])
            + [.disconnect]

        return HStack(spacing: 8) {
            WorkspaceStatusPill(
                hostName: hostName,
                route: store.activeTransportRoute,
                badge: badge,
                height: 36,
                onReadOnlyTap: { store.upgradePromptReason = .readOnlyHost(hostName: hostName) }
            )
            TailnetActionScope(
                store: store,
                retryHost: nil,
                onUpgrade: { store.upgradePromptReason = $0 },
                onOpenSignIn: { store.tailnetSignInSheet = $0 },
                content: { perform in
                    DeckMoreMenuButton(
                        actions: menuActions,
                        store: store,
                        buttonSize: 36,
                        onOpenInputCheck: { showingInputCheck = true },
                        onOpenConnectionCheck: activeHost.map { host in { connectionCheckHost = host } },
                        performTailnetAction: perform,
                        deckToggle: deckToggle
                    )
                }
            )
            .background(measureRegionFrame { WorkspaceMeasuredFrames(floatingBarFrame: $0) })
        }
        .environment(\.colorScheme, .dark)
        .padding(12)
    }

    func statusPillRow(hostName: String, hostInputEnabled: Bool, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            WorkspaceStatusPill(
                hostName: hostName,
                route: store.activeTransportRoute,
                badge: accessBadge(hostInputEnabled: hostInputEnabled),
                height: height,
                onReadOnlyTap: { store.upgradePromptReason = .readOnlyHost(hostName: hostName) }
            )
            Spacer(minLength: 0)
        }
    }

    func accessBadge(hostInputEnabled: Bool) -> WorkspaceAccessBadge? {
        if store.activeHostAccessLevel == .readOnlyDueToTierLimit {
            .readOnly
        } else if !hostInputEnabled {
            .viewOnly
        } else {
            nil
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
