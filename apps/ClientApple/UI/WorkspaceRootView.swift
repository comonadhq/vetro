import CoreProtocol
import SwiftUI
import UniformTypeIdentifiers

private let palette = KitPalette.standard

enum PendingRootSheet: Equatable, Sendable {
    case connect(PairedHostRecord)
    case pairing
    case groupManager
    case connectionCheck(PairedHostRecord)
    case cloudflareAuth(String)
    case upgrade(UpgradePromptReason)
    case tailnetSignIn(TailnetSignInSheet)
}

struct WorkspaceRootView: View {
    let store: WorkspaceStore
    var foldObservationOverride: FoldObservation?
    var isPadOverride: Bool?
    var observesHardwareInput = true
    var onMeasuredFramesChange: (@MainActor (WorkspaceMeasuredFrames) -> Void)?
    #if DEBUG
        var showPrivacySnapshotSentinel = false
    #endif
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State var showingSettingsSheet = false
    @State var detailsHost: PairedHostRecord?
    @State var pendingSheet: PendingRootSheet?
    @State var showingInputCheck = false
    @State var showingGroupManager = false
    @State var showingFileImporter = false
    @State var connectionCheckHost: PairedHostRecord?
    @State var cloudflareAuthHostname: String?
    @State var observedHingePosture: DeviceHingePosture = .unavailable
    @State var observedHingeAngleDegrees: Double?
    @State var isToolFanOpen: Bool
    @State var isMacPanelPresented: Bool
    @State var afterMacPanel: (() -> Void)?
    @AppStorage("workspace.split.pictureShare") var pictureShare = SplitPictureShare.standard

    init(
        store: WorkspaceStore,
        foldObservationOverride: FoldObservation? = nil,
        isPadOverride: Bool? = nil,
        observesHardwareInput: Bool = true,
        isToolFanOpen: Bool = false,
        isMacPanelPresented: Bool = false,
        onMeasuredFramesChange: (@MainActor (WorkspaceMeasuredFrames) -> Void)? = nil
    ) {
        self.store = store
        self.foldObservationOverride = foldObservationOverride
        self.isPadOverride = isPadOverride
        self.observesHardwareInput = observesHardwareInput
        self.onMeasuredFramesChange = onMeasuredFramesChange
        _isToolFanOpen = State(initialValue: isToolFanOpen)
        _isMacPanelPresented = State(initialValue: isMacPanelPresented)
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

    var body: some View {
        ZStack {
            if case let .connected(hostName, _, _) = store.connectionState {
                connectedWorkspace(hostName: hostName)
                    .allowsHitTesting(!isPrivacyLocked)
            } else if !isPrivacyLocked {
                WorkspaceLobbyView(
                    store: store,
                    onOpenSettings: { showingSettingsSheet = true },
                    onOpenPairing: { store.pairingEntry = PairingEntry(macName: $0) },
                    onOpenMacDetails: { detailsHost = $0 },
                    onOpenConnectionCheck: { connectionCheckHost = $0 },
                    onOpenCloudflareAuth: { cloudflareAuthHostname = $0 },
                    onOpenUpgrade: { store.upgradePromptReason = $0 },
                    onOpenTailnetSignIn: { store.tailnetSignInSheet = $0 }
                )
            }

            #if DEBUG
                if showPrivacySnapshotSentinel {
                    Color(red: 1, green: 0, blue: 0)
                        .ignoresSafeArea()
                        .accessibilityIdentifier("vetro.privacySnapshotSentinel")
                }
            #endif

            if !store.connectionState.isConnected, !isPrivacyLocked {
                WorkspaceStatusBannersOverlay(store: store)
            }

            if isPrivacyLocked {
                PrivacyLockOverlayView(store: store)
            }
        }
        .coordinateSpace(name: Self.workspaceCoordinateSpace)
        .onPreferenceChange(WorkspaceRegionFramesKey.self) { frames in
            onMeasuredFramesChange?(frames)
        }
        .sheet(isPresented: unlockedSheetBinding($showingSettingsSheet), onDismiss: presentPendingSheet) {
            SettingsSheetView(
                store: store,
                onConnectHost: { queueAfterSettings(.connect($0)) },
                onOpenPairing: { queueAfterSettings(.pairing) },
                onOpenGroupManager: { queueAfterSettings(.groupManager) },
                onOpenConnectionCheck: { queueAfterSettings(.connectionCheck($0)) },
                onOpenCloudflareAuth: { queueAfterSettings(.cloudflareAuth($0)) },
                onOpenUpgrade: { queueAfterSettings(.upgrade($0)) },
                onOpenTailnetSignIn: { queueAfterSettings(.tailnetSignIn($0)) }
            )
        }
        .sheet(item: unlockedItemSheetBinding($detailsHost), onDismiss: presentPendingSheet) { host in
            MacDetailsSheetView(
                store: store,
                host: host,
                onConnect: { queueAfterDetails(.connect(host)) },
                onOpenConnectionCheck: { queueAfterDetails(.connectionCheck(host)) },
                onOpenCloudflareAuth: { queueAfterDetails(.cloudflareAuth($0)) },
                onOpenUpgrade: { queueAfterDetails(.upgrade($0)) },
                onOpenTailnetSignIn: { queueAfterDetails(.tailnetSignIn($0)) }
            )
        }
        .sheet(item: unlockedItemSheetBinding(pairingEntryBinding), onDismiss: pairingSheetDidClose) { entry in
            PairingSheetView(store: store, macName: entry.macName) { record in
                pendingSheet = .connect(record)
                store.pairingEntry = nil
            }
        }
        .sheet(isPresented: unlockedSheetBinding($showingInputCheck)) {
            InputCheckSheetView(store: store)
        }
        .sheet(isPresented: unlockedSheetBinding($showingGroupManager)) {
            DeviceGroupManagerSheetView(store: store)
        }
        .sheet(
            item: Binding(
                get: { isPrivacyLocked ? nil : store.activeGestureSheet },
                set: { next in
                    if next == nil, !isPrivacyLocked {
                        store.dismissGestureSheet(markFirstRunDismissed: true)
                    }
                }
            )
        ) { mode in
            GestureGuideSheetView(mode: mode) {
                store.dismissGestureSheet(markFirstRunDismissed: true)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { !isPrivacyLocked && store.isToolbarEditorPresented },
                set: { presented in
                    if !presented {
                        store.dismissToolbarEditor()
                    }
                }
            )
        ) {
            ToolbarEditorSheetView(store: store) {
                store.dismissToolbarEditor()
            }
        }
        .sheet(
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
        .sheet(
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
        .sheet(item: careSheetBinding) { sheet in
            careSheetView(for: sheet)
        }
        .sheet(
            isPresented: Binding(
                get: { !isPrivacyLocked && store.displayFocusState.isDisplayFocusSheetPresented },
                set: { store.displayFocusState.isDisplayFocusSheetPresented = $0 }
            )
        ) {
            DisplayFocusSheetView(store: store, displays: activeDisplays)
        }
        .sheet(item: unlockedItemSheetBinding($connectionCheckHost)) { host in
            ConnectionCheckSheetView(
                store: store,
                host: host,
                onUpgrade: { store.upgradePromptReason = $0 }
            )
        }
        .sheet(
            isPresented: Binding(
                get: { !isPrivacyLocked && cloudflareAuthHostname != nil },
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
                get: { !isPrivacyLocked && store.tailnetSignInSheet != nil },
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
                get: { !isPrivacyLocked && store.upgradePromptReason != nil },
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
        .onChange(of: store.faceIDLockController.shouldBlockVideoFrames) { _, isBlocked in
            if isBlocked {
                dismissAllSheetsForLock()
            }
        }
        .onChange(of: store.pairingEntry) { previous, entry in
            if previous == nil, entry != nil {
                dismissSheetsExceptPairing(clearUpgradePrompt: true)
            }
        }
        .onChange(of: store.surfaceLaunchSheetDismissal) { _, dismissal in
            dismissSheets(clearUpgradePrompt: !dismissal.preserveUpgradePrompt)
        }
        .onAppear {
            if store.faceIDLockController.shouldBlockVideoFrames {
                dismissAllSheetsForLock()
            }
        }
        .onChange(of: store.connectionState.isConnected) { _, isConnected in
            if !isConnected {
                isToolFanOpen = false
                isMacPanelPresented = false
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
}

extension WorkspaceRootView {
    var isAnyModalPresented: Bool {
        !isPrivacyLocked
            && (showingSettingsSheet
                || isMacPanelPresented
                || store.menus.isSheetPresented
                || detailsHost != nil
                || store.pairingEntry != nil
                || showingInputCheck
                || showingGroupManager
                || showingFileImporter
                || store.tailnetSignInSheet != nil
                || store.displayFocusState.isDisplayFocusSheetPresented
                || store.activeGestureSheet != nil
                || store.isToolbarEditorPresented
                || store.isResourceSheetPresented
                || store.isHostUpdateSheetPresented
                || store.isSleepConfirmationPresented
                || store.activeCareSheet != nil
                || connectionCheckHost != nil
                || cloudflareAuthHostname != nil
                || store.upgradePromptReason != nil)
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
                    Task { await store.closeCareSheet() }
                }
            }
        )
    }

    @ViewBuilder
    func careSheetView(for sheet: ClientCareSheet) -> some View {
        switch sheet {
        case .cleanup:
            CleanupSheetView(store: store, hostName: connectedHostDisplayName) {
                Task { await store.closeCareSheet() }
            }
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

    func queueAfterSettings(_ next: PendingRootSheet) {
        pendingSheet = next
        showingSettingsSheet = false
    }

    func queueAfterDetails(_ next: PendingRootSheet) {
        pendingSheet = next
        detailsHost = nil
    }

    func dismissAllSheetsForLock() {
        dismissSheets(clearUpgradePrompt: true)
    }

    func dismissSheets(clearUpgradePrompt: Bool) {
        store.pairingEntry = nil
        dismissSheetsExceptPairing(clearUpgradePrompt: clearUpgradePrompt)
    }

    func dismissSheetsExceptPairing(clearUpgradePrompt: Bool) {
        showingSettingsSheet = false
        isToolFanOpen = false
        isMacPanelPresented = false
        store.closeMenuSearch()
        detailsHost = nil
        pendingSheet = nil
        showingInputCheck = false
        showingGroupManager = false
        showingFileImporter = false
        connectionCheckHost = nil
        cloudflareAuthHostname = nil
        store.tailnetSignInSheet = nil
        store.displayFocusState.isDisplayFocusSheetPresented = false
        store.dismissGestureSheet(markFirstRunDismissed: false)
        store.dismissToolbarEditor()
        Task { await store.closeResourceSheet() }
        store.closeHostUpdateSheet()
        Task { await store.closeCareSheet() }
        store.dismissSleepConfirmation()
        if clearUpgradePrompt {
            store.upgradePromptReason = nil
        }
    }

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
                try? await store.connect(to: host)
            }
        case .pairing:
            store.pairingEntry = PairingEntry()
        case .groupManager:
            showingGroupManager = true
        case let .connectionCheck(host):
            connectionCheckHost = host
        case let .cloudflareAuth(hostname):
            cloudflareAuthHostname = hostname
        case let .upgrade(reason):
            store.upgradePromptReason = reason
        case let .tailnetSignIn(sheet):
            store.tailnetSignInSheet = sheet
        }
    }
}
