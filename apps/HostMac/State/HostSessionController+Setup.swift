import Foundation
import InputEngine

struct HostSetupState {
    var isOpen: Bool
    var skipped: Set<HostPermission>
    var hasAskedForScreen: Bool
    var hasAskedForControl = false
    var isScreenGrantedToANewStart = false
    var hasPracticed = false
    var hasActedOnWays = false
    var startsAtSignIn = true
    var isLoginItemRefused = false
    var services = HostSetupServices()

    init(settings: HostSharingSettings) {
        isOpen = isHostSetupOpen(saved: settings.setupProgress, wish: settings.wish)
        skipped = settings.skippedPermissions
        hasAskedForScreen = settings.hasAskedForScreen
    }
}

extension HostSessionController {
    var screenAccess: HostScreenAccess {
        hostScreenAccess(for: HostScreenAccessReading(
            isGranted: screenRecordingPermission == .allowed,
            isGrantedToANewStart: sharing.setup.isScreenGrantedToANewStart,
            hasAsked: sharing.setup.hasAskedForScreen
        ))
    }

    var controlAccess: HostControlAccess {
        hostControlAccess(for: accessibilityPermission, hasAsked: sharing.setup.hasAskedForControl)
    }

    var setupFacts: HostSetupFacts {
        HostSetupFacts(
            isOpen: sharing.setup.isOpen,
            place: sharing.setup.services.place,
            screen: screenAccess,
            control: controlAccess,
            skipped: sharing.setup.skipped,
            isSharing: sharing.wish == .on,
            pairedDevices: pairedDeviceCount,
            hasSession: activeSessionID != nil,
            isViewOnly: isViewOnly || isForcedViewOnly,
            hasPracticed: sharing.setup.hasPracticed,
            hasActedOnWays: sharing.setup.hasActedOnWays || isRemoteSignInInProgress
        )
    }

    var setupPage: HostSetupPage? {
        hostSetupPage(for: setupFacts)
    }

    var newestPhoneName: String? {
        pairedPeers.max { $0.pairedAtUnixSeconds < $1.pairedAtUnixSeconds }?.name
    }

    private var pairedDeviceCount: Int? {
        switch shownDevices {
        case .unread: nil
        case let .loaded(count): count
        case .unreadable, .savedByANewerVersion, .keyMissing: 0
        }
    }

    var setupOwnsPairing: Bool {
        sharing.setup.isOpen && (pairedDeviceCount ?? 0) == 0
    }

    func saveOpenSetup() {
        if sharing.setup.isOpen, sharing.settings.setupProgress == nil {
            sharing.settings.setSetupProgress(.open)
        }
    }

    func skipInSetup(_ permission: HostPermission) {
        sharing.setup.skipped.insert(permission)
        sharing.settings.setSkippedPermissions(sharing.setup.skipped)
    }

    func returnInSetup(to permission: HostPermission) {
        sharing.setup.skipped.remove(permission)
        sharing.settings.setSkippedPermissions(sharing.setup.skipped)
    }

    func showCodeInSetup() async {
        saveOpenSetup()
        await turnSharingOn()
    }

    func canPerformInSetup(_ action: RemoteSetupAction) -> Bool {
        switch action {
        case .cancel, .openAdminConsole, .signOut: true
        case .startHosting, .signIn, .renew, .signInAgain, .retry: isTailnetAvailable && sharing.wish != .off
        }
    }

    func signInFromSetup() async {
        sharing.setup.hasActedOnWays = true
        await shareFromSetupIfNotSet()
        await performRemoteSetupAction(.signIn)
    }

    func finishSetup(with lifecycleStore: HostAppLifecycleStore) async {
        if !sharing.setup.isLoginItemRefused {
            lifecycleStore.setLaunchAtStartup(sharing.setup.startsAtSignIn)
            let isWanted = sharing.setup.startsAtSignIn
            sharing.setup.isLoginItemRefused = isWanted && !lifecycleStore.isLaunchAtStartupEnabled
            guard !sharing.setup.isLoginItemRefused else {
                return
            }
        }
        await finishSetup()
    }

    func finishSetup() async {
        await shareFromSetupIfNotSet()
        sharing.settings.setSetupProgress(.finished)
        endOfferToStayAwake()
        sharing.setup.isOpen = false
    }

    private func shareFromSetupIfNotSet() async {
        guard sharing.wish == .notSet else {
            return
        }
        saveOpenSetup()
        await turnSharingOn()
    }

    func setupWindowDidClose() async {
        dismissPairingOffer()
        await endSharingSetupWork(.pairing)
    }

    func restartVetro() {
        _ = sharing.setup.services.reopen()
    }

    func readControlPermission() -> HostPermissionStatus {
        guard accessibilityChecker.isAccessibilityTrusted() else {
            return .notAllowed
        }
        return accessibilityChecker.canControl(.everyApp) ? .allowed : .someApps
    }

    func lookAtPermissions(alsoInANewStart: Bool) async {
        let hasScreen = screenRecordingChecker.isScreenRecordingGranted()
        if hasScreen != (screenRecordingPermission == .allowed) || readControlPermission() != accessibilityPermission {
            await recheckPermissions()
        }
        guard alsoInANewStart, setupPage == .showScreen(.asked) else {
            return
        }
        let isGranted = await sharing.setup.services.readScreenAccessInANewStart()
        if isGranted, screenAccess == .asked {
            sharing.setup.isScreenGrantedToANewStart = true
        }
    }
}
