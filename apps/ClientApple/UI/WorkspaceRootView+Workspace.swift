import CoreProtocol
import SwiftUI
import UIKit

private let palette = KitPalette.standard

extension WorkspaceRootView {
    static let workspaceCoordinateSpace = "WorkspaceLayoutSpace"

    static func layoutAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.12)
    }

    private var slideFromBottom: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom)
    }

    func connectedWorkspace(hostName: String) -> some View {
        GeometryReader { proxy in
            let snapshot = layoutSnapshot(proxy: proxy)
            let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
            workspaceRegions(
                layout: layout,
                snapshot: snapshot,
                hostName: hostName
            )
            .frame(width: snapshot.containerSize.width, height: snapshot.containerSize.height, alignment: .topLeading)
            .offset(x: -proxy.safeAreaInsets.leading, y: -proxy.safeAreaInsets.top)
            .background((layout.pose == .full ? .black : palette.canvas.color).ignoresSafeArea())
            .persistentSystemOverlays(layout.pose == .full ? .hidden : .automatic)
            .statusBarHidden(layout.pose == .full)
            .onAppear {
                store.pictureRegionChanged(to: layout.videoFrame.size)
                store.updateViewportPixels(size: layout.displaySize(on: snapshot.containerSize), scale: displayScale)
            }
            .onChange(of: layout.videoFrame.size) { _, size in
                store.pictureRegionChanged(to: size)
                store.updateViewportPixels(size: layout.displaySize(on: snapshot.containerSize), scale: displayScale)
            }
        }
        .sheet(isPresented: commandsSheet, onDismiss: runAfterMacPanel) {
            CommandsSheetView(store: store, actions: searchableActions, isReadOnlyMac: isReadOnlyMac) { action in
                afterMacPanel = action
                store.closeMenuSearch()
            }
        }
        .sensoryFeedback(.success, trigger: store.menus.pressCount)
        .modifier(
            HingeStateObserverModifier { posture, angle in
                observedHingePosture = posture
                observedHingeAngleDegrees = angle
            }
        )
        .modifier(
            HardwareInputObserverModifier { hasHardwareInput in
                if isPadIdiom, observesHardwareInput {
                    store.hardwareInputChanged(isConnected: hasHardwareInput)
                }
            }
        )
        .background(
            PhysicalKeyboardCaptureView(
                store: store,
                shouldCaptureFocus: store.isSceneActive
                    && !isAnyModalPresented
                    && !store.faceIDLockController.shouldBlockVideoFrames
            )
            .frame(width: 0, height: 0)
        )
        .onChange(of: store.inputBlockReason, initial: true) {
            store.showInputBlockNotice()
        }
        .defersSystemGestures(on: .all)
    }

    private var isReadOnlyMac: Bool {
        store.activeHostAccessLevel == .readOnlyDueToTierLimit
    }

    private var isPadIdiom: Bool {
        isPadOverride ?? (UIDevice.current.userInterfaceIdiom == .pad)
    }

    private func layoutSnapshot(proxy: GeometryProxy) -> FoldGeometrySnapshot {
        let insets = proxy.safeAreaInsets
        let videoSize = store.videoRenderer.videoSize
        let live = FoldObservation(
            hingePosture: observedHingePosture,
            hingeAngleDegrees: observedHingeAngleDegrees,
            divisionRegion: FoldGeometryAdapter.activeDivisionRegion(in: proxy)
        )
        return FoldGeometrySnapshot(
            containerSize: CGSize(
                width: proxy.size.width + insets.leading + insets.trailing,
                height: proxy.size.height + insets.top + insets.bottom
            ),
            safeArea: insets,
            observation: (foldObservationOverride ?? live).inScreenSpace(insets),
            view: store.screenSetup.view,
            isKeyboardShown: store.screenSetup.isKeyboardShown,
            isPad: isPadIdiom,
            pictureAspect: videoSize.height > 0 ? videoSize.width / videoSize.height : 16.0 / 10.0,
            pictureShare: pictureShare,
            showsShortcutBar: store.isShortcutBarVisible
        )
    }

    func workspaceRegions(
        layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        hostName: String
    ) -> some View {
        ZStack(alignment: .topLeading) {
            Group {
                WorkspaceVideoRegionView(
                    store: store,
                    hostName: hostName,
                    isPrivacyLocked: isPrivacyLocked,
                    showsPointer: layout.showsPointer(for: store.screenSetup),
                    uncoveredBand: layout.uncoveredBand
                )
                .contentShape(Rectangle())
                .background(measureRegionFrame { WorkspaceMeasuredFrames(videoFrame: $0) })
                .placed(in: layout.videoFrame)
                if !isPrivacyLocked {
                    controls(layout: layout)
                    if let divider = layout.dividerFrame {
                        SplitDividerView(
                            share: $pictureShare,
                            reachedShare: layout.reachedShare(of: pictureShare, in: snapshot.containerSize),
                            containerHeight: snapshot.containerSize.height
                        )
                        .placed(in: divider)
                    }
                    bannerRegion(layout: layout, snapshot: snapshot)
                }
            }
            .accessibilityHidden(isToolFanOpen)
            if !isPrivacyLocked {
                toolLayer(
                    layout: layout,
                    snapshot: snapshot,
                    hostName: hostName
                )
            }
        }
        .animation(Self.layoutAnimation(reduceMotion: reduceMotion), value: layout)
    }

    @ViewBuilder
    private func controls(layout: WorkspaceLayoutRects) -> some View {
        let isFloating = layout.keyboard?.arrangement == .halves && layout.pose == .full
        if let trackpad = layout.trackpadFrame {
            TrackpadSurfaceView(
                store: store,
                isInputEnabled: store.isEffectiveInputEnabled,
                isPrivacyLocked: store.faceIDLockController.shouldBlockVideoFrames
            )
            .background(measureRegionFrame { WorkspaceMeasuredFrames(trackpadFrame: $0) })
            .placed(in: trackpad)
            .transition(slideFromBottom)
        }
        if let bar = layout.shortcutBarFrame {
            ShortcutBarView(store: store, height: 36)
                .padding(6)
                .background(layout.pose == .full ? .clear : DeckPalette.keyboardPanel.color)
                .placed(in: bar)
                .transition(.opacity)
        }
        if let keyboard = layout.keyboard {
            MacKeyboardView(store: store, placement: keyboard, isFloating: isFloating)
                .background(measureRegionFrame { WorkspaceMeasuredFrames(keyboardFrame: $0) })
                .placed(in: keyboard.frame)
                .transition(slideFromBottom.combined(with: .opacity))
        }
    }

    private func bannerRegion(layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> some View {
        let top = layout.pose == .full ? max(snapshot.safeArea.top, 8) : 0
        return WorkspaceStatusBannersOverlay(store: store)
            .frame(maxWidth: 560)
            .frame(width: layout.videoFrame.width, height: max(0, layout.videoFrame.height - top), alignment: .top)
            .offset(x: layout.videoFrame.minX, y: layout.videoFrame.minY + top)
    }

    @ViewBuilder
    private func toolLayer(
        layout: WorkspaceLayoutRects,
        snapshot: FoldGeometrySnapshot,
        hostName: String
    ) -> some View {
        if isToolFanOpen {
            Color.black.opacity(0.28)
                .frame(width: snapshot.containerSize.width, height: snapshot.containerSize.height)
                .contentShape(.rect)
                .onTapGesture { isToolFanOpen = false }
                .accessibilityHidden(true)
                .transition(.opacity)
        }
        let buttonCenter = FoldGeometryAdapter.toolButtonCenter(for: layout, snapshot: snapshot)
        ToolFanView(
            setup: store.screenSetup,
            isOverPicture: layout.pose == .full,
            canSplit: FoldGeometryAdapter.canSplit(snapshot),
            blockedReason: isReadOnlyMac ? "This Mac is read-only." : store.inputBlockReason?.title,
            fanFits: FoldGeometryAdapter.fanFits(above: buttonCenter, snapshot: snapshot),
            listFrame: FoldGeometryAdapter.toolListFrame(for: buttonCenter, snapshot: snapshot)
                .offsetBy(dx: -buttonCenter.x, dy: -buttonCenter.y),
            isOpen: $isToolFanOpen,
            onSelect: selectTool
        )
        .background(measureRegionFrame { WorkspaceMeasuredFrames(toolButtonFrame: $0) })
        .position(buttonCenter)
        .sheet(isPresented: $isMacPanelPresented, onDismiss: runAfterMacPanel) {
            TailnetActionScope(
                store: store,
                retryHost: nil,
                onUpgrade: { store.upgradePromptReason = $0 },
                onOpenSignIn: { store.tailnetSignInSheet = $0 },
                content: { perform in
                    MacPanelView(
                        store: store,
                        hostName: hostName,
                        isReadOnlyMac: isReadOnlyMac,
                        actions: MacPanelActions(
                            openFileImporter: { showingFileImporter = true },
                            openInputCheck: { showingInputCheck = true },
                            openConnectionCheck: activeHost.map { host in { connectionCheckHost = host } },
                            openReadOnlyOptions: {
                                store.upgradePromptReason = .readOnlyHost(hostName: hostName)
                            },
                            performTailnetAction: perform
                        ),
                        closeThen: { action in
                            afterMacPanel = action
                            isMacPanelPresented = false
                        }
                    )
                }
            )
        }
    }

    private var commandsSheet: Binding<Bool> {
        Binding(get: { store.menus.isSheetPresented }, set: { if !$0 { store.closeMenuSearch() } })
    }

    private var searchableActions: [VetroAction] {
        let tools = ScreenTool.offered(canSplit: false).filter { $0 != .commands }.map { tool in
            VetroAction(id: tool.rawValue, title: tool.title, systemImage: tool.systemImage) { selectTool(tool) }
        }
        let sendFile = VetroAction(
            id: "sendFile",
            title: "Send File",
            systemImage: "arrow.up.doc",
            isEnabled: store.isEffectiveInputEnabled && store.fileTransferMenuMode == .send
        ) { showingFileImporter = true }
        let endSession = VetroAction(id: "endSession", title: "End Session", systemImage: "xmark.circle") {
            await store.disconnect(reason: "user disconnected")
        }
        return tools + store.soundAndClipboardActions + [sendFile] + store.macToolActions + [endSession]
    }

    private func runAfterMacPanel() {
        let action = afterMacPanel
        afterMacPanel = nil
        if !isPrivacyLocked {
            action?()
        }
    }

    private func selectTool(_ tool: ScreenTool) {
        switch tool {
        case .mac:
            isMacPanelPresented = true
        case .windows:
            store.displayFocusState.isDisplayFocusSheetPresented = true
        case .commands:
            store.openMenuSearch()
        case .pointer, .touch, .split, .keyboard:
            withAnimation(Self.layoutAnimation(reduceMotion: reduceMotion)) {
                store.selectScreenTool(tool)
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

private extension View {
    func placed(in frame: CGRect) -> some View {
        self.frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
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
        } else if let inputBlock = store.visibleInputBlock {
            bannerSlot { InputBlockBannerView(reason: inputBlock) { store.dismissInputBlockNotice() } }
        } else if let menuNotice = store.menus.notice {
            bannerSlot { dismissibleStatusBanner(menuNotice, systemImage: "command") { store.dismissMenuNotice() } }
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
