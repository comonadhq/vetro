import CoreProtocol
import SwiftUI
import UniformTypeIdentifiers

private let palette = KitPalette.standard

enum PendingRootSheet: Equatable, Sendable {
    case connect(PairedHostRecord)
    case planPage
    case tailnetSignIn(TailnetSignInSheet)
    case connectionCheck(PairedHostRecord)
    case endOfSample
}

struct WorkspaceRootView: View {
    let store: WorkspaceStore
    var foldObservationOverride: FoldObservation?
    var isPadOverride: Bool?
    var observesHardwareInput = false
    var onMeasuredFramesChange: (@MainActor (WorkspaceMeasuredFrames) -> Void)?
    #if DEBUG
        var showPrivacySnapshotSentinel = false
    #endif
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    @State var pendingSheet: PendingRootSheet?
    @State var showingFileImporter = false
    @State var observedHingePosture: DeviceHingePosture = .unavailable
    @State var observedHingeAngleDegrees: Double?
    @State var isToolFanOpen: Bool
    @State var isMacPanelPresented: Bool
    @State private var firstScreenQuery: String
    @State private var hasRoomForApprovalSeam = false
    @State var afterMacPanel: (() -> Void)?
    @State var keyboardPull: KeyboardPull?
    @AppStorage("workspace.split.pictureShare") var pictureShare = SplitPictureShare.standard

    init(
        store: WorkspaceStore,
        foldObservationOverride: FoldObservation? = nil,
        isPadOverride: Bool? = nil,
        observesHardwareInput: Bool = false,
        isToolFanOpen: Bool = false,
        isMacPanelPresented: Bool = false,
        firstScreenQuery: String = "",
        onMeasuredFramesChange: (@MainActor (WorkspaceMeasuredFrames) -> Void)? = nil
    ) {
        self.store = store
        self.foldObservationOverride = foldObservationOverride
        self.isPadOverride = isPadOverride
        self.observesHardwareInput = observesHardwareInput
        self.onMeasuredFramesChange = onMeasuredFramesChange
        _isToolFanOpen = State(initialValue: isToolFanOpen)
        _isMacPanelPresented = State(initialValue: isMacPanelPresented)
        _firstScreenQuery = State(initialValue: firstScreenQuery)
    }

    var isPrivacyLocked: Bool {
        store.faceIDLockController.shouldBlockVideoFrames
    }

    private var activeDisplays: [DisplayDescriptor] {
        if case let .connected(_, displays, _) = store.connectionState {
            return displays
        }
        return []
    }

    @ViewBuilder private var firstScreen: some View {
        if let attempt = store.pendingConnectAttempt, attempt.hasPlan {
            ConnectingView(store: store, attempt: attempt)
        } else {
            WorkspaceLobbyView(
                store: store,
                isPad: isPadIdiom,
                query: $firstScreenQuery,
                onOpenSettings: { store.openPage = .settings },
                onOpenPairing: { store.pairingEntry = PairingEntry(macName: $0) },
                onOpenTailnetSignIn: { store.openTailnetSignIn($0) },
                onOpenHome: openHome
            )
        }
    }

    var body: some View {
        ZStack {
            if case let .connected(hostName, _, _) = store.connectionState {
                connectedWorkspace(hostName: hostName)
                    .allowsHitTesting(!isPrivacyLocked)
            } else if !isPrivacyLocked, let sample = store.firstScreen.sample {
                SampleMacView(
                    visit: sample,
                    foldObservationOverride: foldObservationOverride,
                    isPadOverride: isPadOverride,
                    observesHardwareInput: observesHardwareInput
                )
            } else if !isPrivacyLocked {
                firstScreen
                    .messagesAtTheBottom(of: store, isCovered: !isStripOnTheWorkspace)
            }

            #if DEBUG
                if showPrivacySnapshotSentinel {
                    Color(red: 1, green: 0, blue: 0)
                        .overlay(alignment: .top) {
                            Text(verbatim: "PIN 4821")
                                .font(.system(size: 64, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.top, 180)
                        }
                        .ignoresSafeArea()
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("vetro.privacySnapshotSentinel")
                }
            #endif

            PrivacyLockLayer(store: store).zIndex(1)
        }
        .overlayPreferenceValue(WorkspaceRegionFramesKey.self, touchRests)
        .coordinateSpace(name: Self.workspaceCoordinateSpace)
        .kitAnnouncing(store.spokenDownloadEnd)
        .modifier(GuideCardObserverModifier(store: store))
        .onPreferenceChange(WorkspaceRegionFramesKey.self) { frames in
            onMeasuredFramesChange?(frames)
        }
        .closingSheet(item: unlockedItemSheetBinding(openPageBinding), onDismiss: presentPendingSheet) { page in
            switch page {
            case .settings:
                SettingsSheetView(
                    store: store,
                    initialDestination: store.shownFunction?.place.settingsDestination,
                    onCheckConnection: { closePage(thenOpen: .connectionCheck($0)) },
                    onOpenPlanPage: { closePage(thenOpen: .planPage) }
                )
            case let .macDetails(host):
                MacDetailsSheetView(store: store, host: host) { closePage(thenOpen: .tailnetSignIn($0)) }
            case let .macDetailsPage(host, page):
                MacDetailsPageView(store: store, host: host, page: page)
            case .ownMac:
                OwnMacView(onSetUp: { closePage(thenOpen: .endOfSample) }, onClose: { store.openPage = nil })
            }
        }
        .closingSheet(item: unlockedItemSheetBinding(pairingEntryBinding), onDismiss: pairingSheetDidClose) { entry in
            PairingSheetView(store: store, macName: entry.macName) { record in
                pendingSheet = .connect(record)
                store.pairingEntry = nil
            }
        }
        .closingSheet(
            isPresented: Binding(
                get: { !isPrivacyLocked && store.isResourceSheetPresented },
                set: { presented in
                    if !presented {
                        Task { await store.closeResourceSheet() }
                    }
                }
            )
        ) {
            ResourceSheetView(store: store, hostName: connectedHostDisplayName) {
                Task { await store.closeResourceSheet() }
            }
        }
        .closingSheet(
            isPresented: Binding(
                get: { !isPrivacyLocked && store.isHostUpdateSheetPresented },
                set: { presented in
                    if !presented {
                        store.closeHostUpdateSheet()
                    }
                }
            )
        ) {
            HostUpdateSheetView(store: store, hostName: connectedHostDisplayName) {
                store.closeHostUpdateSheet()
            }
        }
        .modifier(PhotoSheets(store: store))
        .closingSheet(item: careSheetBinding) { sheet in
            careSheetView(for: sheet)
        }
        .closingSheet(
            isPresented: Binding(
                get: { !isPrivacyLocked && store.displayFocusState.isDisplayFocusSheetPresented },
                set: { store.displayFocusState.isDisplayFocusSheetPresented = $0 }
            )
        ) {
            DisplayFocusSheetView(store: store, displays: activeDisplays, onOpenMacUpdate: openMacUpdateFromWindows)
        }
        .closingSheet(
            isPresented: Binding(
                get: { !isPrivacyLocked && store.tailnetSignInSheet != nil },
                set: { presented in
                    if !presented {
                        store.tailnetSignInSheet = nil
                    }
                }
            )
        ) {
            TailnetSignInSheetView(
                store: store,
                mac: store.macOfTailnetSignIn,
                isRenewing: store.tailnetSignInSheet == .renew
            )
        }
        .closingSheet(
            isPresented: Binding(
                get: { !isPrivacyLocked && store.isPlanPagePresented },
                set: { presented in
                    if !presented, !isPrivacyLocked, store.isPlanPagePresented {
                        store.closePlanPage()
                    }
                }
            )
        ) {
            PersonalUpgradeSheetView(store: store)
        }
        .fileImporter(
            isPresented: unlockedSheetBinding($showingFileImporter),
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let url = urls.first {
                Task { await store.sendFile(at: url) }
            }
        }
        .confirmationDialog(
            "Put Mac to Sleep?",
            isPresented: Binding(
                get: { !isPrivacyLocked && store.isSleepConfirmationPresented },
                set: { presented in
                    if !presented {
                        store.dismissSleepConfirmation()
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("Sleep Mac", role: .destructive) {
                Task { await store.requestSleepMac() }
            }
            Button("Cancel", role: .cancel) {
                store.dismissSleepConfirmation()
            }
        } message: {
            Text("Putting this Mac to sleep ends the active Session.")
        }
        .environment(\.hasRoomForApprovalSeam, hasRoomForApprovalSeam)
        .onGeometryChange(for: Bool.self) { proxy in
            proxy.size.height >= ApprovalSeam.minimumHeight
        } action: { hasRoomForApprovalSeam = $0 }
        .modifier(VetroOptics())
        .onChange(of: store.activityUpdate) { store.refreshConnectionActivity() }
        .onChange(of: store.faceIDLockController.shouldBlockVideoFrames) { _, isBlocked in
            if isBlocked {
                dismissAllSheetsForLock()
            }
        }
        .onChange(of: store.pairingEntry) { previous, entry in
            if previous == nil, entry != nil {
                dismissSheetsExceptPairing(keepsPlanPage: false)
            }
        }
        .onChange(of: store.surfaceLaunchSheetDismissal) { _, dismissal in
            store.pairingEntry = nil
            dismissSheetsExceptPairing(
                keepsPlanPage: dismissal.keepsPlanPage,
                keepsCleanup: dismissal.keepsCleanup,
                keepsPhotos: dismissal.keepsPhotos
            )
        }
        .onAppear {
            if store.faceIDLockController.shouldBlockVideoFrames {
                dismissAllSheetsForLock()
            }
        }
        .onChange(of: store.connectionState.isConnected) { _, isConnected in
            if isConnected {
                firstScreenQuery = ""
            } else {
                isToolFanOpen = false
                isMacPanelPresented = false
            }
        }
        .showingFunctions(of: store)
        .tellingMessages(of: store, in: messagePlace)
        .onChange(of: store.firstScreen.arrived) { _, function in
            if let function, !isPrivacyLocked {
                store.firstScreen.arrived = nil
                openHome(of: FunctionHit(function: function, mac: nil, block: nil))
            }
        }
        .onChange(of: store.isMacPictureShown, initial: true) { _, isShown in
            store.holdScreen(for: .session, isShown)
        }
        .modifier(DictationDownloadQuestion(store: store, isOwner: false))
        .onChange(of: isAnyModalPresented) { _, modalPresented in
            if modalPresented {
                store.endSample()
            } else {
                store.shownFunction = nil
                store.screenState.searchedFunction = nil
            }
            Task {
                await store.setModalPresented(modalPresented)
            }
        }
        .task {
            await store.startDiscoveryAndLoad()
        }
    }
}

extension WorkspaceRootView {
    var capturesHardwareKeys: Bool {
        store.isSceneActive
            && !isAnyModalPresented
            && !store.isAnswerPanelOpen
            && !isPrivacyLocked
    }

    var isAnyModalPresented: Bool {
        !isPrivacyLocked
            && (store.openPage != nil
                || isMacPanelPresented
                || store.menus.isSheetPresented
                || store.productivity.shortcutEditor != nil
                || store.gamepad.isSheetPresented
                || store.pairingEntry != nil
                || showingFileImporter
                || store.tailnetSignInSheet != nil
                || store.displayFocusState.isDisplayFocusSheetPresented
                || store.showsPhotoPages && store.productivity.photos.isShown
                || store.isResourceSheetPresented
                || store.isHostUpdateSheetPresented
                || store.isSleepConfirmationPresented
                || store.isDictationQuestionOpen
                || store.activeCareSheet != nil
                || store.isPlanPagePresented)
    }

    #if DEBUG
        func showingPrivacySnapshotSentinel(_ isShown: Bool) -> Self {
            var copy = self
            copy.showPrivacySnapshotSentinel = isShown
            return copy
        }
    #endif

    var activeHost: PairedHostRecord? {
        guard let activeKey = store.activeConnectedHostPublicKeyHex else {
            return nil
        }
        return store.pairedHosts.first { $0.publicKeyHex == activeKey }
    }

    var connectedHostDisplayName: String {
        if case let .connected(hostName, _, _) = store.connectionState {
            return hostName
        }
        return activeHost?.hostName ?? String(localized: "Mac")
    }
}

private extension WorkspaceRootView {
    var careSheetBinding: Binding<ClientCareSheet?> {
        Binding(
            get: { isPrivacyLocked ? nil : store.activeCareSheet },
            set: { next in
                if next == nil, !isPrivacyLocked {
                    Task { await store.closeOpenCareSheet() }
                }
            }
        )
    }

    @ViewBuilder
    func careSheetView(for sheet: ClientCareSheet) -> some View {
        switch sheet {
        case .freeUpSpace:
            FreeUpSpaceSheetView(
                store: store,
                hostName: connectedHostDisplayName,
                onOpenMacUpdate: { Task { await store.updateMacForCleanup() } },
                onDismiss: { Task { await store.closeFreeUpSpace() } }
            )
        case .removeApp:
            RemoveAppSheetView(store: store, hostName: connectedHostDisplayName) {
                Task { await store.closeCareSheet() }
            }
        }
    }

    func unlockedSheetBinding(_ flag: Binding<Bool>) -> Binding<Bool> {
        Binding(
            get: { !isPrivacyLocked && flag.wrappedValue },
            set: { presented in
                if !presented {
                    flag.wrappedValue = false
                }
            }
        )
    }

    func unlockedItemSheetBinding<Item: Sendable>(_ item: Binding<Item?>) -> Binding<Item?> {
        Binding(
            get: { store.faceIDLockController.shouldBlockVideoFrames ? nil : item.wrappedValue },
            set: { next in
                if next == nil {
                    item.wrappedValue = nil
                }
            }
        )
    }

    var pairingEntryBinding: Binding<PairingEntry?> {
        Binding(get: { store.pairingEntry }, set: { store.pairingEntry = $0 })
    }

    var openPageBinding: Binding<WorkspacePage?> {
        Binding(get: { store.openPage }, set: { store.openPage = $0 })
    }

    func closePage(thenOpen next: PendingRootSheet) {
        pendingSheet = next
        store.openPage = nil
    }

    func dismissAllSheetsForLock() {
        store.pairingEntry = nil
        dismissSheetsExceptPairing(keepsPlanPage: false, keepsCleanup: true, keepsPhotos: true)
    }
}

extension WorkspaceRootView {
    func dismissSheetsExceptPairing(keepsPlanPage: Bool, keepsCleanup: Bool = false, keepsPhotos: Bool = false) {
        store.openPage = nil
        isToolFanOpen = false
        isMacPanelPresented = false
        store.closeMenuSearch()
        store.closeShortcutEditor()
        store.setGamepadSheet(isPresented: false)
        if !keepsPhotos {
            store.closePhotos()
        }
        pendingSheet = nil
        showingFileImporter = false
        store.tailnetSignInSheet = nil
        store.displayFocusState.isDisplayFocusSheetPresented = false
        Task { await store.closeResourceSheet() }
        store.closeHostUpdateSheet()
        if !keepsCleanup {
            Task { await store.closeOpenCareSheet() }
        }
        store.dismissSleepConfirmation()
        if !keepsPlanPage {
            store.replacePlanPage()
        }
    }
}

private extension WorkspaceRootView {
    func pairingSheetDidClose() {
        store.pendingTailnetPairing = nil
        presentPendingSheet()
    }

    func presentPendingSheet() {
        guard !store.faceIDLockController.shouldBlockVideoFrames, let next = pendingSheet else {
            pendingSheet = nil
            return
        }
        pendingSheet = nil
        switch next {
        case let .connect(host):
            Task {
                guard !store.faceIDLockController.shouldBlockVideoFrames else {
                    return
                }
                store.openMac(host)
            }
        case .planPage:
            store.openPlanPageAfterSettings()
        case let .tailnetSignIn(sheet):
            store.openTailnetSignIn(sheet)
        case let .connectionCheck(host):
            store.openPage = .macDetailsPage(host, .connectionCheck)
        case .endOfSample:
            store.sampleReceiver?.end()
        }
    }
}
