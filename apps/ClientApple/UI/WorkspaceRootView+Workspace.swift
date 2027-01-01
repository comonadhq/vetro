import CoreProtocol
import SwiftUI
import UIKit

private let palette = KitPalette.standard

extension WorkspaceRootView {
    static let workspaceCoordinateSpace = "WorkspaceLayoutSpace"

    static func layoutAnimation(reduceMotion: Bool) -> Animation? {
        KitMotion.follow.animation(reduceMotion: reduceMotion)
    }

    private var slideFromBottom: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom)
    }

    func connectedWorkspace(hostName: String) -> some View {
        GeometryReader { proxy in
            let form = layoutSnapshot(proxy: proxy)
            let snapshot = form.playing(hasGamepad: store.screenSetup.hasGamepad)
            let sized = form.sizingTheDisplay(hasGamepad: store.screenSetup.hasGamepad)
            let places = sessionPlaces(in: snapshot)
            let layout = places.layout
            workspaceRegions(
                places: places,
                hostName: hostName
            )
            .frame(width: snapshot.containerSize.width, height: snapshot.containerSize.height, alignment: .topLeading)
            .offset(x: -proxy.safeAreaInsets.leading, y: -proxy.safeAreaInsets.top)
            .background((layout.pose == .full ? .black : palette.canvas.color).ignoresSafeArea())
            .persistentSystemOverlays(layout.pose == .full ? .hidden : .automatic)
            .statusBarHidden(layout.pose == .full)
            .modifier(commandSheets(facts: functionFacts(in: snapshot)))
            .onChange(of: store.tabletopDeck(for: form), initial: true) { _, open in
                if let open { store.setTabletopDeck(open) }
            }
            .onDisappear { store.setTabletopDeck(false) }
            .onChange(of: places.frame(of: .picture)?.size ?? .zero, initial: true) { _, size in
                store.pictureRegionChanged(to: size)
            }
            .onChange(of: places.topRow, initial: true) { _, height in
                store.screenState.topRow = height
            }
            .onChange(of: FoldGeometryAdapter.displayFit(for: sized), initial: true) { _, fit in
                store.displayFitChanged(to: fit)
            }
            .onChange(of: store.canRequestDeviceDisplay) {
                store.settleDeviceDisplay()
            }
            .background { keyboardCapture(places: places) }
        }
        .ignoresSafeArea(.keyboard)
        .sensoryFeedback(.success, trigger: store.menus.pressCount + store.windows.doneCount)
        .modifier(HingeStateObserverModifier { posture, angle in
            observedHingePosture = posture
            observedHingeAngleDegrees = angle
        })
        .modifier(HardwareObserverModifier(store: store, isObserving: observesHardwareInput, isPad: isPadIdiom))
        .modifier(ModeClock(tool: store.pictureTool))
        .onChange(of: isToolFanOpen, initial: true) { _, isOpen in
            store.toolFanChanged(isOpen: isOpen)
        }
        .onChange(of: store.isDictationInUse) { store.settleWaitingKeyboard() }
        .onChange(of: store.readyInputSurfaceRevision, initial: true) {
            store.settleWaitingKeyboard()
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

    private func sessionPlaces(in snapshot: FoldGeometrySnapshot) -> SessionPlaces {
        let layout = FoldGeometryAdapter.computeLayout(for: snapshot)
        let places = SessionPlaces(
            layout: layout,
            snapshot: snapshot,
            panel: approvalPlacement(for: layout, snapshot: snapshot),
            panelKeepsMessages: store.isJobPanelOpen,
            canSwapKeyboard: store.canSwapKeyboard,
            pulledKeys: keyboardPull?.goal == .show ? keysToShow(in: snapshot) : nil,
            isSpeedCardOpen: store.screenState.isSpeedCardOpen,
            isComposing: store.isPhoneKeyboardOpen && !store.screenState.composition.isEmpty,
            isPasswordBarOpen: store.isPasswordInputActive,
            isPasswordBarExpanded: store.showsPasswordBarQuickRow,
            hasSpeedSentence: layout.trackpadFrame == nil && store.screenSetup.model == .touch,
            gamepadMoves: store.gamepad.settings.moves,
            guideCardHeight: guideCardHeight,
            messageHeight: messageHeight,
            keepsPictureFree: store.isFingerStepShown,
            hasFitPill: store.fitPill != nil
        )
        return store.blockedPanel.map { places.blocked(by: $0.reason) } ?? places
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
            phoneKeyboardHeight: store.shownKeyboard == .phone ? phoneKeyboardHeight(on: screen) : nil,
            isLeftHanded: store.isLeftHanded,
            badgeRow: store.isMicrophoneRunning ? store.screenState.topRow + FoldGeometryAdapter.badgeSize.height : 0,
            zoom: store.screenState.settledZoom
        )
    }

    func workspaceRegions(places: SessionPlaces, hostName: String) -> some View {
        let layout = places.layout
        return ZStack(alignment: .topLeading) {
            Group {
                WorkspaceVideoRegionView(
                    store: store,
                    hostName: hostName,
                    isPrivacyLocked: isPrivacyLocked,
                    showsPointer: layout.showsPointer(for: store.screenSetup),
                    uncoveredBand: layout.uncoveredBand,
                    buttons: places.buttons.offsetBy(dx: -layout.videoFrame.minX, dy: -layout.videoFrame.minY),
                    coveredByControls: isToolFanOpen
                )
                .contentShape(Rectangle())
                .background(measureRegionFrame { WorkspaceMeasuredFrames(videoFrame: $0) })
                .placed(.picture, in: places)
                .accessibilityHidden(true, isEnabled: places.panel?.coversPicture == true)
                if !isPrivacyLocked, places.panel == nil {
                    if places.block != nil {
                        blockedPanel(places: places)
                    } else if let layout = places.gamepad {
                        gamepad(layout: layout, places: places)
                    } else {
                        controls(places: places)
                    }
                    if layout.dividerFrame != nil {
                        SplitDividerView(
                            store: store,
                            share: $pictureShare,
                            reachedShare: layout.reachedShare(of: pictureShare, in: places.snapshot.containerSize),
                            containerHeight: places.snapshot.containerSize.height
                        )
                        .placed(.splitDivider, in: places)
                    }
                }
                if !isPrivacyLocked {
                    messages(places: places)
                }
                if !isPrivacyLocked, places.panel == nil {
                    speedCard(places: places)
                }
            }
            .accessibilityHidden(true, isEnabled: isToolFanOpen)
            if !isPrivacyLocked {
                toolLayer(places: places, hostName: hostName)
                approvalPanel(in: places)
            }
        }
        .animation(Self.layoutAnimation(reduceMotion: reduceMotion), value: layout)
        .animation(Self.layoutAnimation(reduceMotion: reduceMotion), value: places.panel)
        .animation(Self.layoutAnimation(reduceMotion: reduceMotion), value: places.block)
        .sensoryFeedback(.impact(weight: .light), trigger: store.thumbRest.changeCount)
        .onChange(of: keyboardPull != nil, initial: true) { _, isDown in
            store.keyboardPulled(isDown: isDown)
        }
        .onChange(of: FoldGeometryAdapter.hasKeyHalves(in: places.snapshot), initial: true) { _, hasKeyHalves in
            store.thumbRest.hasKeyHalves = hasKeyHalves
        }
    }

    private func gamepad(layout: GamepadLayout, places: SessionPlaces) -> some View {
        GamepadView(
            store: store,
            layout: layout,
            board: places.layout.trackpadFrame,
            readsTilt: observesHardwareInput
        )
        .frame(width: places.snapshot.containerSize.width, height: places.snapshot.containerSize.height)
        .transition(.opacity)
    }

    @ViewBuilder
    private func controls(places: SessionPlaces) -> some View {
        let layout = places.layout
        let isFloating = places.keys?.arrangement == .halves && layout.pose == .full
        if layout.trackpadFrame != nil {
            TrackpadSurfaceView(
                store: store,
                isInputEnabled: store.isEffectiveInputEnabled,
                isPrivacyLocked: store.faceIDLockController.shouldBlockVideoFrames,
                takesInput: store.takesTrackpadInput,
                mode: store.pictureMode,
                coveredByControls: isToolFanOpen
            )
            .overlay { TrackpadWord(store: store, isCovered: places.hasMessageOnTrackpad) }
            .overlay {
                if case .tabletop = layout.pose {
                    VetroOpticalEdge(outline: RoundedRectangle(cornerRadius: KitRadius.tile)).padding(4)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .bottom) {
                if places.keys != nil, !isFloating {
                    TrackpadDivider()
                }
            }
            .background(measureRegionFrame { WorkspaceMeasuredFrames(trackpadFrame: $0) })
            .placed(.trackpad, in: places)
            .transition(slideFromBottom)
            if let card = store.visibleGuideCard, !places.isSpeedCardOpen, !places.messageSpot.isOnTrackpad {
                WorkspaceGuideCard(store: store, card: card)
                    .refusingPalms(for: store)
                    .placed(.guideCard, in: places, alignment: .top)
            }
        }
        if let bar = layout.shortcutBarFrame {
            ShortcutBarView(store: store, height: 36)
                .padding(6)
                .padding(places.snapshot.coveredSides(of: bar))
                .background(layout.pose == .full ? .clear : DeckPalette.keyboardPanel.color)
                .placed(.shortcutBar, in: places)
                .transition(.opacity)
        }
        if let keyboard = places.keys {
            MacKeyboardView(
                store: store,
                placement: keyboard,
                isFloating: isFloating,
                coveredByControls: isToolFanOpen
            )
            .background(measureRegionFrame { WorkspaceMeasuredFrames(keyboardFrame: $0) })
            .modifier(PulledKeys(
                pull: keyboardPull,
                way: places.snapshot.containerSize.height - keyboard.frame.minY,
                areReady: layout.keyboard != nil
            ))
            .placed(.keys, in: places)
            .transition(slideFromBottom.combined(with: .opacity))
        }
    }

    @ViewBuilder
    private func messages(places: SessionPlaces) -> some View {
        let hasTrackpad = places.layout.trackpadFrame != nil
        if let picture = places.frame(of: .picture), let message = places.frame(of: .message),
           hasTrackpad || !places.isSpeedCardOpen {
            let spot = places.messageSpot
            WorkspaceStatusBannersOverlay(
                store: store,
                showsGuide: !hasTrackpad || places.snapshot.hasGamepad || spot.isOnTrackpad,
                isCovered: !isStripOnTheWorkspace,
                isStripLow: !spot.isOnTrackpad
                    && store.isFingerStripLow(on: picture.size, above: message.maxY - picture.minY),
                start: spot.start
            )
            .frame(maxWidth: FoldGeometryAdapter.widestBanner)
            .placed(.message, in: places, alignment: .top)
        }
    }

    @ViewBuilder
    private func toolLayer(places: SessionPlaces, hostName: String) -> some View {
        let screen = places.snapshot.containerSize
        if isToolFanOpen {
            Color.black.opacity(0.28)
                .frame(width: screen.width, height: screen.height)
                .contentShape(.rect)
                .onTapGesture { isToolFanOpen = false }
                .accessibilityHidden(true)
                .transition(.opacity)
        }
        if places.panel == nil {
            phoneKeyboardLayer(places: places)
                .accessibilityHidden(isToolFanOpen)
            keyboardHandles(places: places)
            zoomPill(places: places)
            fitPill(places: places)
            toolButton(places: places, hostName: hostName)
        }
        Color.clear
            .frame(width: 0, height: 0)
            .closingSheet(isPresented: $isMacPanelPresented, onDismiss: runAfterMacPanel) {
                MacPanelView(
                    store: store,
                    hostName: hostName,
                    actions: MacPanelActions(
                        openFileImporter: { showingFileImporter = true },
                        openMacDetails: activeHost.map { host in { store.openPage = .macDetails(host) } },
                        openSettings: { store.openPage = .settings }
                    ),
                    screenHeight: screen.height - places.snapshot.safeArea.top - places.snapshot.safeArea.bottom,
                    closeThen: { action in
                        afterMacPanel = action
                        isMacPanelPresented = false
                    }
                )
                .statusBarHidden(places.layout.pose == .full)
            }
            .closingSheet(isPresented: Binding(
                get: { store.gamepad.isSheetPresented },
                set: { store.setGamepadSheet(isPresented: $0) }
            )) {
                GamepadSheetView(store: store)
            }
    }

    private var displayChoices: DisplayShortcuts? {
        guard isToolFanOpen else { return nil }
        let choices = store.displayShortcuts
        guard !choices.isEmpty else { return nil }
        let session = store.activeSessionToken
        return DisplayShortcuts(choices: choices, isEnabled: store.canSwitchDisplay) { id in
            guard store.canSwitchDisplay, isToolFanOpen else { return }
            isToolFanOpen = false
            Task { await store.chooseDisplay(id, session: session) }
        }
    }

    private func toolButton(places: SessionPlaces, hostName: String) -> some View {
        let button = places.frame(of: .toolButton) ?? .zero
        return ToolFanView(
            setup: store.shownScreenSetup,
            isOverPicture: places.layout.pose == .full,
            facts: functionFacts(in: places.snapshot),
            blocked: store.inputBlockReason.map(store.blockNotice),
            macLine: macLine(of: hostName),
            listFrame: places.toolList.offsetBy(dx: -button.midX, dy: -button.midY),
            isLeftHanded: store.isLeftHanded,
            isOpen: toolFan,
            onSelect: { tool in
                if !store.isPalmOnControls {
                    selectTool(tool)
                }
            },
            onEnd: { store.runUnlessPalm(endSession) },
            displays: displayChoices,
            keyboardChoice: keyboardChoice,
            speak: speakChoice,
            gamepad: gamepadTools
        )
        .gesture(PalmGuard(store: store))
        .background(measureRegionFrame { WorkspaceMeasuredFrames(toolButtonFrame: $0) })
        .modifier(KeyboardPullGesture(
            goal: .show,
            isOn: !isToolFanOpen && store.shownKeyboard == nil && !places.snapshot.hasGamepad && places.block == nil,
            isPalm: { store.isPalmOnControls },
            pull: $keyboardPull,
            keysHeight: { keysToShow(in: places.snapshot)?.frame.height ?? 0 },
            onGoal: { store.moveKeyboard(isShown: true) }
        ))
        .opacity(strengthBesideThePull)
        .modifier(PracticeEndPulse(isOn: store.visibleGuideCard == .practice(.finished)))
        .placed(.toolButton, in: places)
        .id(places.layout.keyboard?.arrangement)
        .transition(.opacity)
    }

    private var toolFan: Binding<Bool> {
        Binding(
            get: { isToolFanOpen },
            set: { isOpen in
                if !store.isPalmOnControls {
                    isToolFanOpen = isOpen
                }
            }
        )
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
        case .mac where store.isSample, .windows where store.isSample, .commands where store.isSample:
            store.openPage = .ownMac
        case .mac:
            isMacPanelPresented = true
        case .windows:
            store.displayFocusState.isDisplayFocusSheetPresented = true
        case .commands:
            store.endGamepad()
            store.openMenuSearch()
        case .pointer, .touch, .split, .keyboard:
            withAnimation(Self.layoutAnimation(reduceMotion: reduceMotion)) {
                store.selectScreenTool(tool)
            }
        }
        store.noteUse(of: .tool(tool))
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

extension WorkspaceRootView {
    func openMacUpdateFromWindows() {
        Task { await store.updateMacForWindows() }
    }
}

private struct TrackpadDivider: View {
    @Environment(\.pixelLength) private var pixel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if scheme == .dark {
            Rectangle().fill(KitPalette.standard.textSecondary.color)
                .frame(height: pixel)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
