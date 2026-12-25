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

    var spokenNotice: LocalizedStringResource? {
        guard !store.faceIDLockController.shouldBlockVideoFrames else {
            return nil
        }
        return store.displayFocusState.surfaceNoticeBanner ?? store.macUnlockState.noticeMessage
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
            .sheet(isPresented: isCommandsSheetPresented, onDismiss: runAfterMacPanel) {
                commandsSheet(facts: functionFacts(in: snapshot))
            }
            .onChange(of: layout.videoFrame.size, initial: true) { _, size in
                store.pictureRegionChanged(to: size)
            }
            .onChange(of: FoldGeometryAdapter.displayFit(for: snapshot), initial: true) { _, fit in
                store.displayFitChanged(to: fit)
            }
            .onChange(of: store.canRequestDeviceDisplay) {
                store.settleDeviceDisplay()
            }
            .background { keyboardCapture(layout: layout) }
        }
        .ignoresSafeArea(.keyboard)
        .sensoryFeedback(.success, trigger: store.menus.pressCount)
        .modifier(
            HingeStateObserverModifier { posture, angle in
                observedHingePosture = posture
                observedHingeAngleDegrees = angle
            }
        )
        .modifier(
            HardwareInputObserverModifier { isConnected, hasKeyboard in
                guard observesHardwareInput else {
                    return
                }
                store.hardwareChanged(hasInput: isConnected, hasKeyboard: hasKeyboard, isPad: isPadIdiom)
            }
        )
        .onChange(of: isToolFanOpen, initial: true) { _, isOpen in
            store.toolFanChanged(isOpen: isOpen)
        }
        .modifier(PhoneKeyboardObserverModifier(
            onCover: store.phoneKeyboardCovers,
            onHide: { isFloating, isLandscape in
                store.phoneKeyboardHidden(isFloating: isFloating || !isPadIdiom, isLandscape: isLandscape)
            }
        ))
        .onChange(of: store.inputBlockReason, initial: true) {
            store.showInputBlockNotice()
        }
        .defersSystemGestures(on: .all)
    }

    var isPadIdiom: Bool {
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
        let screen = CGSize(
            width: proxy.size.width + insets.leading + insets.trailing,
            height: proxy.size.height + insets.top + insets.bottom
        )
        return FoldGeometrySnapshot(
            containerSize: screen,
            safeArea: insets,
            observation: (foldObservationOverride ?? live).inScreenSpace(insets),
            view: store.screenSetup.view,
            isKeyboardShown: store.shownKeyboard == .mac,
            isPad: isPadIdiom,
            pictureAspect: videoSize.height > 0 ? videoSize.width / videoSize.height : 16.0 / 10.0,
            pictureShare: pictureShare,
            showsShortcutBar: store.isShortcutBarVisible,
            phoneKeyboardHeight: store.shownKeyboard == .phone
                ? store.screenState.phoneKeyboardHeights[screen.isLandscape]
                : nil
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
                    controls(layout: layout, snapshot: snapshot)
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
    private func controls(layout: WorkspaceLayoutRects, snapshot: FoldGeometrySnapshot) -> some View {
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
            if let card = store.visibleGuideCard {
                WorkspaceGuideCard(store: store, card: card)
                    .padding(FoldGeometryAdapter.guideCardInsets(
                        in: layout, snapshot: snapshot, hasSwapButton: store.canSwapKeyboard
                    ))
                    .placed(in: trackpad, alignment: .top)
            }
        }
        if let bar = layout.shortcutBarFrame {
            ShortcutBarView(store: store, height: 36)
                .padding(6)
                .padding(snapshot.coveredSides(of: bar))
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
        WorkspaceStatusBannersOverlay(store: store, showsGuide: layout.trackpadFrame == nil)
            .frame(maxWidth: 560)
            .placed(in: FoldGeometryAdapter.bannerArea(in: layout, snapshot: snapshot), alignment: .top)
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
            setup: store.shownScreenSetup,
            isOverPicture: layout.pose == .full,
            facts: functionFacts(in: snapshot),
            blockedReason: store.inputBlockReason?.title,
            fanFits: FoldGeometryAdapter.fanFits(above: buttonCenter, snapshot: snapshot),
            listFrame: FoldGeometryAdapter.toolListFrame(for: buttonCenter, snapshot: snapshot)
                .offsetBy(dx: -buttonCenter.x, dy: -buttonCenter.y),
            isOpen: $isToolFanOpen,
            onSelect: selectTool
        )
        .background(measureRegionFrame { WorkspaceMeasuredFrames(toolButtonFrame: $0) })
        .position(buttonCenter)
        .background { phoneKeyboardLayer(layout: layout, buttonCenter: buttonCenter) }
        .sheet(isPresented: $isMacPanelPresented, onDismiss: runAfterMacPanel) {
            MacPanelView(
                store: store,
                hostName: hostName,
                actions: MacPanelActions(
                    openFileImporter: { showingFileImporter = true },
                    openMacDetails: activeHost.map { host in { store.openPage = .macDetails(host) } },
                    openSettings: { store.openPage = .settings }
                ),
                closeThen: { action in
                    afterMacPanel = action
                    isMacPanelPresented = false
                }
            )
        }
    }

    func runAfterMacPanel() {
        let action = afterMacPanel
        afterMacPanel = nil
        if !isPrivacyLocked {
            action?()
        }
    }

    func selectTool(_ tool: ScreenTool) {
        store.finishPhoneText()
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
        store.noteToolUse(tool)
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
    func placed(in frame: CGRect, alignment: Alignment = .center) -> some View {
        self.frame(width: frame.width, height: frame.height, alignment: alignment)
            .offset(x: frame.minX, y: frame.minY)
    }
}

struct WorkspaceStatusBannersOverlay: View {
    let store: WorkspaceStore
    var showsGuide = false

    var body: some View {
        if let notice = store.displayFocusState.surfaceNoticeBanner,
           store.connectionState.isConnected, !store.faceIDLockController.shouldBlockVideoFrames {
            bannerSlot {
                dismissibleStatusBanner(
                    notice,
                    systemImage: "display.trianglebadge.exclamationmark",
                    tint: .orange,
                    onDismiss: store.dismissSurfaceNotice
                )
            }
        } else if case let .notice(unlockNotice, isFailure) = store.macUnlockBannerPresentation {
            bannerSlot {
                dismissibleStatusBanner(
                    unlockNotice,
                    systemImage: isFailure ? "exclamationmark.triangle.fill" : "lock.open.fill",
                    tint: isFailure ? .orange : .blue
                ) { store.dismissMacUnlockNotice() }
            }
        } else if store.macUnlockBannerPresentation == .prompt {
            bannerSlot { WorkspaceMacUnlockBannerView(store: store) }
        } else if let inputBlock = store.visibleInputBlock {
            bannerSlot {
                InputBlockBannerView(reason: inputBlock, nextStep: store.nextStep(for: inputBlock)) {
                    store.dismissInputBlockNotice()
                }
            }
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
        } else if showsGuide, let card = store.visibleGuideCard {
            bannerSlot { WorkspaceGuideCard(store: store, card: card) }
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
        KitBanner {
            KitBannerSymbol(systemImage: store.fileTransferProgress.symbolName)
        } message: {
            Text(message)
        } actions: {
            if store.fileTransferProgress.canCancel {
                KitBannerButton(title: "Cancel") {
                    Task { await store.cancelActiveFileTransfer() }
                }
            } else if !store.fileTransferProgress.isActive {
                KitBannerButton(title: "Dismiss", action: store.dismissFileTransferProgress)
            }
        }
    }

    private func dictationBannerView(_ banner: ClientDictationBanner) -> some View {
        let isActive = store.dictationState.isActive
        return KitBanner {
            KitBannerSymbol(systemImage: isActive ? "mic.fill" : "mic.slash", tint: isActive ? .blue : .orange)
        } message: {
            switch banner {
            case let .localized(resource):
                Text(resource)
            case let .verbatim(text):
                Text(verbatim: text)
                    .lineLimit(2)
                    .truncationMode(.head)
            }
        } actions: {
            if isActive {
                KitBannerButton(title: "Stop") {
                    Task { await store.stopDictation() }
                }
            } else {
                KitBannerButton(title: "Dismiss", action: store.dismissDictationBanner)
            }
        }
    }

    private func dismissibleStatusBanner(
        _ message: LocalizedStringResource,
        systemImage: String,
        tint: KitTint = .blue,
        onDismiss: @escaping () -> Void
    ) -> some View {
        KitBanner {
            KitBannerSymbol(systemImage: systemImage, tint: tint)
        } message: {
            Text(message)
        } actions: {
            KitBannerButton(title: "Dismiss", action: onDismiss)
        }
    }
}
