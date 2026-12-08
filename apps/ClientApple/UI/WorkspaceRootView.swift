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

enum WorkspaceDeckVisibility: Equatable, Sendable {
    case automatic
    case hidden
    case shown

    func afterHardwareInputChange(hasHardwareInput: Bool) -> Self {
        if !hasHardwareInput, self == .shown {
            return .automatic
        }
        return self
    }

    @MainActor
    static func showDeck(for store: WorkspaceStore, isPad: Bool, hasHardwareInput: Bool) -> Self {
        if isPad, hasHardwareInput {
            store.inputMode = .macKeyboard
            return .shown
        }
        return .automatic
    }

    static func hideDeck(isPad: Bool, hasHardwareInput: Bool) -> Self {
        (isPad && hasHardwareInput) ? .automatic : .hidden
    }
}

struct WorkspaceRootView: View {
    let store: WorkspaceStore
    var foldObservationOverride: FoldObservation?
    var isPadOverride: Bool?
    var hardwareInputOverride: Bool?
    var deckVisibilityOverride: WorkspaceDeckVisibility?
    var onMeasuredFramesChange: (@MainActor (WorkspaceMeasuredFrames) -> Void)?
    #if DEBUG
        var showPrivacySnapshotSentinel = false
    #endif
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @Environment(\.verticalSizeClass) var verticalSizeClass
    @Environment(\.displayScale) var displayScale
    @State var showingSettingsSheet = false
    @State var detailsHost: PairedHostRecord?
    @State var pendingSheet: PendingRootSheet?
    @State var showingPairingSheet = false
    @State var showingInputCheck = false
    @State var showingGroupManager = false
    @State var showingFileImporter = false
    @State var connectionCheckHost: PairedHostRecord?
    @State var cloudflareAuthHostname: String?
    @State var observedHingePosture: DeviceHingePosture = .unavailable
    @State var observedHingeAngleDegrees: Double?
    @State var observedHardwareInput = false
    @State var deckVisibility: WorkspaceDeckVisibility = .automatic

    private var isPrivacyLocked: Bool {
        store.faceIDLockController.shouldBlockVideoFrames
    }

    var isAnyModalPresented: Bool {
        !isPrivacyLocked
            && (showingSettingsSheet
                || detailsHost != nil
                || showingPairingSheet
                || showingInputCheck
                || showingGroupManager
                || showingFileImporter
                || store.tailnetSignInSheet != nil
                || store.displayFocusState.isDisplayFocusSheetPresented
                || store.activeGestureSheet != nil
                || store.isToolbarEditorPresented
                || store.isResourceSheetPresented
                || store.isSleepConfirmationPresented
                || store.activeCareSheet != nil
                || connectionCheckHost != nil
                || cloudflareAuthHostname != nil
                || store.upgradePromptReason != nil)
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
                        onOpenSettings: { showingSettingsSheet = true },
                        onOpenPairing: { showingPairingSheet = true },
                        onOpenMacDetails: { detailsHost = $0 },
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

            statusBannersOverlay

            if store.faceIDLockController.shouldBlockVideoFrames {
                PrivacyLockOverlayView(store: store)
            }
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
        .sheet(isPresented: unlockedSheetBinding($showingPairingSheet)) {
            PairingSheetView(store: store)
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
        .onAppear {
            if store.faceIDLockController.shouldBlockVideoFrames {
                dismissAllSheetsForLock()
            }
        }
        .onChange(of: store.connectionState.isConnected) { _, isConnected in
            if !isConnected {
                deckVisibility = .automatic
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
        return activeHost?.hostName ?? "Mac"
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

    @ViewBuilder
    var statusBannersOverlay: some View {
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
        } else if let transferText = store.fileTransferProgress.summaryText,
                  store.connectionState.isConnected,
                  !store.faceIDLockController.shouldBlockVideoFrames {
            VStack {
                fileTransferBanner(transferText)
                Spacer()
            }
            .zIndex(5)
        } else if let dictationText = store.dictationState.bannerText,
                  store.connectionState.isConnected,
                  !store.faceIDLockController.shouldBlockVideoFrames {
            VStack {
                dictationBanner(dictationText)
                Spacer()
            }
            .zIndex(5)
        } else if let clipText = store.clipboardPushStatus.noticeText,
                  store.connectionState.isConnected,
                  !store.faceIDLockController.shouldBlockVideoFrames {
            VStack {
                dismissibleStatusBanner(clipText, systemImage: "doc.on.clipboard") {
                    store.dismissClipboardPushStatus()
                }
                Spacer()
            }
            .zIndex(5)
        } else if let powerText = store.lastPowerActionNotice,
                  store.connectionState.isConnected,
                  !store.faceIDLockController.shouldBlockVideoFrames {
            VStack {
                dismissibleStatusBanner(powerText, systemImage: "power") {
                    store.clearPowerActionNotice()
                }
                Spacer()
            }
            .zIndex(5)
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

    func queueAfterSettings(_ next: PendingRootSheet) {
        pendingSheet = next
        showingSettingsSheet = false
    }

    func queueAfterDetails(_ next: PendingRootSheet) {
        pendingSheet = next
        detailsHost = nil
    }

    func dismissAllSheetsForLock() {
        showingSettingsSheet = false
        detailsHost = nil
        pendingSheet = nil
        showingPairingSheet = false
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
        Task { await store.closeCareSheet() }
        store.dismissSleepConfirmation()
        store.upgradePromptReason = nil
    }

    func presentPendingSheet() {
        guard !store.faceIDLockController.shouldBlockVideoFrames, let next = pendingSheet else {
            pendingSheet = nil
            return
        }
        pendingSheet = nil
        switch next {
        case let .connect(host):
            Task { try? await store.connect(to: host) }
        case .pairing:
            showingPairingSheet = true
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
