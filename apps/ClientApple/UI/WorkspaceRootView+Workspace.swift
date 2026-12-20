import CoreProtocol
import SwiftUI
import UIKit

private let palette = KitPalette.standard

extension WorkspaceRootView {
    static let workspaceCoordinateSpace = "WorkspaceLayoutSpace"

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
                deckVisibility = deckVisibility.afterHardwareInputChange(hasHardwareInput: hasHardwareInput)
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
        .defersSystemGestures(on: .all)
    }

    private var isPadIdiom: Bool {
        isPadOverride ?? (UIDevice.current.userInterfaceIdiom == .pad)
    }

    private var hasHardwareInput: Bool {
        hardwareInputOverride ?? observedHardwareInput
    }

    private func workspaceGeometryContent(
        proxy: GeometryProxy,
        hostName: String,
        hostInputEnabled: Bool
    ) -> some View {
        let activeVisibility = deckVisibilityOverride ?? deckVisibility
        let liveObservation = FoldObservation(
            hingePosture: observedHingePosture,
            hingeAngleDegrees: observedHingeAngleDegrees,
            divisionRegion: FoldGeometryAdapter.activeDivisionRegion(in: proxy)
        )
        let snapshot = FoldGeometrySnapshot(
            containerSize: proxy.size,
            observation: foldObservationOverride ?? liveObservation,
            horizontalSizeClass: horizontalSizeClass,
            isPad: isPadIdiom,
            hasHardwareInput: hasHardwareInput && activeVisibility != .shown,
            prefersFullScreen: activeVisibility == .hidden
        )
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        return workspaceRegions(
            layout: layout,
            containerSize: proxy.size,
            hostName: hostName,
            hostInputEnabled: hostInputEnabled
        )
        .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        .onAppear {
            store.updateViewportPixels(size: proxy.size, scale: displayScale)
        }
        .onChange(of: proxy.size) { _, newSize in
            store.updateViewportPixels(size: newSize, scale: displayScale)
        }
    }

    func workspaceRegions(
        layout: WorkspaceLayoutRects,
        containerSize: CGSize,
        hostName: String,
        hostInputEnabled: Bool
    ) -> some View {
        ZStack(alignment: .topLeading) {
            WorkspaceVideoRegionView(
                store: store,
                hostName: hostName,
                isFullScreen: layout.pose == .fullScreen,
                cornerRadius: layout.pose == .fullScreen ? 0 : DeckMetrics.panelRadius,
                isPrivacyLocked: isPrivacyLocked
            )
            .contentShape(Rectangle())
            .background(measureRegionFrame { WorkspaceMeasuredFrames(videoFrame: $0) })
            .frame(width: layout.videoFrame.width, height: layout.videoFrame.height)
            .offset(x: layout.videoFrame.minX, y: layout.videoFrame.minY)
            .zIndex(0)

            if !isPrivacyLocked {
                if layout.pose == .fullScreen {
                    floatingFullScreenBar(
                        hostName: hostName,
                        hostInputEnabled: hostInputEnabled,
                        containerWidth: containerSize.width
                    )
                    .frame(width: containerSize.width, height: containerSize.height, alignment: .top)
                    .zIndex(2)
                } else {
                    WorkspaceTopStripView(
                        store: store,
                        hostName: hostName,
                        route: store.activeTransportRoute,
                        badge: accessBadge(hostInputEnabled: hostInputEnabled),
                        height: layout.utilityStripFrame.height,
                        onOpenConnectionCheck: activeHost.map { host in { connectionCheckHost = host } },
                        onReadOnlyTap: { store.upgradePromptReason = .readOnlyHost(hostName: hostName) }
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
                        onHideDeck: hideDeck,
                        onOpenFileImporter: { showingFileImporter = true }
                    )
                    .background(measureRegionFrame { WorkspaceMeasuredFrames(controlsFrame: $0) })
                    .frame(width: layout.controlsFrame.width, height: layout.controlsFrame.height)
                    .offset(x: layout.controlsFrame.minX, y: layout.controlsFrame.minY)
                    .zIndex(1)
                }

                let bannerFrame = Self.statusBannerContainerFrame(for: layout, containerSize: containerSize)
                WorkspaceStatusBannersOverlay(store: store)
                    .frame(width: bannerFrame.width, height: bannerFrame.height, alignment: .top)
                    .offset(x: bannerFrame.minX, y: bannerFrame.minY)
                    .zIndex(5)
            }
        }
    }

    private static func statusBannerContainerFrame(
        for layout: WorkspaceLayoutRects,
        containerSize: CGSize
    ) -> CGRect {
        switch layout.pose {
        case .fullScreen:
            return CGRect(x: 0, y: 48, width: containerSize.width, height: max(0, containerSize.height - 48))
        case .standard, .compact:
            let top = layout.utilityStripFrame.height > 0 ? layout.utilityStripFrame.maxY : 0
            return CGRect(x: 0, y: top, width: containerSize.width, height: max(0, containerSize.height - top))
        case .vertical, .tabletop:
            return layout.videoFrame
        }
    }

    func floatingFullScreenBar(
        hostName: String,
        hostInputEnabled: Bool,
        containerWidth: CGFloat
    ) -> some View {
        let badge = accessBadge(hostInputEnabled: hostInputEnabled)
        let showsKeyboardAction = store.inputMode == .macKeyboard || (isPadIdiom && hasHardwareInput)
        let openConnectionCheck = activeHost.map { host in { connectionCheckHost = host } }
        let menuActions: [DeckAction] = [
            .displayFocus,
            .inputCheck,
            .connectionCheck
        ]
            + (store.workspaceSignInAction != nil ? [.signIn] : [])
        let trailingClusterWidth: CGFloat = 36 * 3 + 6 * 2
        let leadingSlotWidth: CGFloat? = containerWidth >= 360 ? trailingClusterWidth : nil

        return HStack(spacing: 6) {
            WorkspaceDisconnectButton(size: 36) {
                Task { await WorkspaceTopStripActions.disconnectImmediately(store: store) }
            }
            .frame(width: leadingSlotWidth, alignment: .leading)
            Spacer(minLength: 0)
            WorkspaceStatusPill(
                hostName: hostName,
                route: store.activeTransportRoute,
                badge: badge,
                height: 36,
                onTap: openConnectionCheck,
                onReadOnlyTap: { store.upgradePromptReason = .readOnlyHost(hostName: hostName) }
            )
            .background(measureRegionFrame { WorkspaceMeasuredFrames(fullScreenStatusPillFrame: $0) })
            .layoutPriority(-1)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                WorkspaceFullScreenTrackpadButton(store: store, size: 36)
                showDeckButton(showsKeyboardAction: showsKeyboardAction)
                TailnetActionScope(
                    store: store,
                    retryHost: nil,
                    onUpgrade: { store.upgradePromptReason = $0 },
                    onOpenSignIn: { store.tailnetSignInSheet = $0 },
                    content: { perform in
                        DeckMoreMenuButton(
                            mode: .fullScreen,
                            actions: menuActions,
                            store: store,
                            buttonSize: 36,
                            onOpenInputCheck: { showingInputCheck = true },
                            onOpenConnectionCheck: openConnectionCheck,
                            onHideDeck: hideDeck,
                            performTailnetAction: perform,
                            onOpenFileImporter: { showingFileImporter = true }
                        )
                    }
                )
            }
        }
        .frame(maxWidth: .infinity)
        .background(measureRegionFrame { WorkspaceMeasuredFrames(floatingBarFrame: $0) })
        .environment(\.colorScheme, .dark)
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }

    private func hideDeck() {
        deckVisibility = WorkspaceDeckVisibility.hideDeck(
            isPad: isPadIdiom,
            hasHardwareInput: hasHardwareInput
        )
    }

    private func showDeckButton(showsKeyboardAction: Bool) -> some View {
        Button {
            deckVisibility = WorkspaceDeckVisibility.showDeck(
                for: store,
                isPad: isPadIdiom,
                hasHardwareInput: hasHardwareInput
            )
        } label: {
            Image(systemName: showsKeyboardAction ? "keyboard" : "arrow.down.right.and.arrow.up.left")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.textBarGlyph.color)
                .frame(width: 36, height: 36)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(palette.barButton.color).interactive(), in: .circle)
        .accessibilityLabel(showsKeyboardAction ? "Show Keyboard" : "Show Trackpad")
        .accessibilityIdentifier("workspace.showDeckButton")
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

private struct WorkspaceVideoRegionView: View {
    let store: WorkspaceStore
    let hostName: String
    let isFullScreen: Bool
    let cornerRadius: CGFloat
    let isPrivacyLocked: Bool

    var body: some View {
        VideoDisplaySurfaceView(renderer: store.videoRenderer, cursorState: store.cursorState)
            .overlay {
                if !isPrivacyLocked {
                    IndirectPointerCaptureView(
                        store: store,
                        hostName: hostName,
                        isRelativeTrackpadModeActive: isFullScreen && store.isFullScreenTrackpadMode,
                        isInputEnabled: store.isEffectiveInputEnabled,
                        hasRenderedFrame: store.videoRenderer.hasRenderedFrame,
                        isPrivacyLocked: false
                    )
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct WorkspaceStatusBannersOverlay: View {
    let store: WorkspaceStore

    var body: some View {
        if store.failoverStatus.isVisibleBanner, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot {
                FailoverStatusBannerView(store: store)
            }
        } else if let notice = store.displayFocusState.surfaceNoticeBanner,
                  store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot { surfaceNoticeBanner(notice) }
        } else if case let .notice(unlockNotice, isFailure) = store.macUnlockBannerPresentation {
            bannerSlot {
                dismissibleStatusBanner(
                    unlockNotice,
                    systemImage: isFailure ? "exclamationmark.triangle.fill" : "lock.open.fill",
                    symbolColor: isFailure ? KitTint.orange.color : KitTint.blue.color
                ) { store.dismissMacUnlockNotice() }
            }
        } else if store.macUnlockBannerPresentation == .prompt {
            bannerSlot { WorkspaceMacUnlockBannerView(store: store) }
        } else if let transferText = store.fileTransferProgress.summaryText,
                  store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot { fileTransferBanner(transferText) }
        } else if let dictationBanner = store.dictationState.banner,
                  store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot { dictationBannerView(dictationBanner) }
        } else if let clipText = store.clipboardPushStatus.noticeText,
                  store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot {
                dismissibleStatusBanner(clipText, systemImage: "doc.on.clipboard") {
                    store.dismissClipboardPushStatus()
                }
            }
        } else if let powerText = store.lastPowerActionNotice, store.connectionState.isConnected,
                  !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot { dismissibleStatusBanner(powerText, systemImage: "power") { store.clearPowerActionNotice() } }
        } else if let updateNotice = store.hostUpdateState.completionNotice, store.connectionState.isConnected,
                  !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot {
                dismissibleStatusBanner(updateNotice, systemImage: "checkmark.circle.fill") {
                    store.dismissHostUpdateCompletionNotice()
                }
            }
        }
    }

    private func bannerSlot(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            content()
                .background(measureBannerFrame)
            Spacer(minLength: 0)
        }
        .zIndex(5)
    }

    private var measureBannerFrame: some View {
        GeometryReader { bannerProxy in
            Color.clear.preference(
                key: WorkspaceRegionFramesKey.self,
                value: WorkspaceMeasuredFrames(
                    statusBannerFrame: bannerProxy.frame(in: .named(WorkspaceRootView.workspaceCoordinateSpace))
                )
            )
        }
    }

    private func fileTransferBanner(_ message: LocalizedStringResource) -> some View {
        HStack(spacing: 10) {
            Image(systemName: store.fileTransferProgress.symbolName)
                .foregroundStyle(KitTint.blue.color)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(1)
            Spacer(minLength: 4)
            if store.fileTransferProgress.canCancel {
                Button("Cancel") {
                    Task { await store.cancelActiveFileTransfer() }
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
            } else if !store.fileTransferProgress.isActive {
                Button("Dismiss") {
                    store.dismissFileTransferProgress()
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private func surfaceNoticeBanner(_ message: LocalizedStringResource) -> some View {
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

    private func dictationBannerView(_ banner: ClientDictationBanner) -> some View {
        HStack(spacing: 10) {
            Image(systemName: store.dictationState.isActive ? "mic.fill" : "mic.slash")
                .foregroundStyle(store.dictationState.isActive ? KitTint.blue.color : KitTint.orange.color)
                .accessibilityHidden(true)
            Group {
                switch banner {
                case let .localized(resource):
                    Text(resource)
                case let .verbatim(text):
                    Text(verbatim: text)
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(palette.textPrimary.color)
            .lineLimit(2)
            Spacer(minLength: 4)
            if store.dictationState.isActive {
                Button("Stop") {
                    Task { await store.stopDictation() }
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
            } else {
                Button("Dismiss") {
                    store.dismissDictationBanner()
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(palette.textPrimary.color)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular.tint(palette.barButton.color), in: .capsule)
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private func dismissibleStatusBanner(
        _ message: LocalizedStringResource,
        systemImage: String,
        symbolColor: Color = KitTint.blue.color,
        onDismiss: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(symbolColor)
                .accessibilityHidden(true)
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(palette.textPrimary.color)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("Dismiss", action: onDismiss)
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
}
