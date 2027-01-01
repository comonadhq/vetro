import Foundation
import InputEngine

struct HostSetupState {
    var isOpen: Bool
    var skipped: Set<HostPermission>
    var hasAskedForControl = false
    var hasPracticed = false
    var hasActedOnWays = false
    var startsAtSignIn = true
    var isLoginItemRefused = false
    var services = HostSetupServices()

    init(settings: HostSharingSettings) {
        isOpen = isHostSetupOpen(saved: settings.setupProgress, wish: settings.wish)
        skipped = settings.skippedPermissions
    }
}

extension HostSessionController {
    var controlAccess: HostControlAccess {
        hostControlAccess(for: accessibilityPermission, hasAsked: sharing.setup.hasAskedForControl)
    }

    var setupFacts: HostSetupFacts {
        HostSetupFacts(
            isOpen: sharing.setup.isOpen,
            place: sharing.setup.services.place,
            screen: sharing.screen,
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

    var isHomeWayReady: Bool {
        isHosting && sharing.hasNetwork && sharing.localNetwork != .refused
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
        let wasRefused = sharing.setup.isLoginItemRefused
        let isWanted = sharing.setup.startsAtSignIn
        lifecycleStore.setLaunchAtStartup(isWanted)
        sharing.setup.isLoginItemRefused = isWanted && !lifecycleStore.isLaunchAtStartupEnabled
        guard wasRefused || !sharing.setup.isLoginItemRefused else {
            return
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
        guard setupOwnsPairing else {
            return
        }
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
        readScreenSwitch()
        if readControlPermission() != accessibilityPermission {
            await recheckPermissions()
        }
        let isShown = !sharing.setup.isOpen || setupPage == .showScreen(sharing.screen)
        guard alsoInANewStart, isShown, sharing.screen.needsANewStart,
              let isOn = await sharing.setup.services.readScreenAccessInANewStart()
        else {
            return
        }
        noteScreen(.newStartRead(isOn: isOn))
    }
}
