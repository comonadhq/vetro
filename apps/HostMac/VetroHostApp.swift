import AccessibilityReader
import AppKit
import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import InputEngine
import NetworkAdapters
import SwiftUI
import TailnetLive
import TransportCore
import VirtualDisplayRuntime

@MainActor
final class HostApplicationDelegate: NSObject, NSApplicationDelegate {
    var environment: [String: String] = ProcessInfo.processInfo.environment
    var runLock: HostRunLock?
    var signInFolderParent = FileManager.default.temporaryDirectory
    let setupWindow = HostSetupWindow()
    let settingsDoor = HostSettingsDoor.main
    var lifecycleStore: HostAppLifecycleStore?
    var opensSettingsAtLaunch = false
    weak var controller: HostSessionController? {
        didSet {
            startSharingIfReady()
        }
    }

    private var didFinishLaunching = false
    private var didStartSharing = false
    private var didCompleteShutdown = false

    func applicationDidFinishLaunching(_: Notification) {
        didFinishLaunching = true
        removeAbandonedSignInFolders()
        startSharingIfReady()
    }

    private func removeAbandonedSignInFolders() {
        guard !HostAppBootstrap.isRunningUnderTests(environment: environment) else {
            return
        }
        Task.detached(priority: .utility) { [signInFolderParent] in
            CloudflaredSignInProvisioner.removeStaleStagingDirectories(in: signInFolderParent)
        }
    }

    private func startSharingIfReady() {
        guard didFinishLaunching,
              !didStartSharing,
              !HostAppBootstrap.isRunningUnderTests(environment: environment),
              let activeController = controller
        else {
            return
        }
        didStartSharing = true
        activeController.ask.services.shortcut.update(on: activeController)
        AskIntentDoor.mac = activeController
        if let lifecycleStore {
            setupWindow.follow(activeController, lifecycleStore: lifecycleStore)
        }
        if opensSettingsAtLaunch {
            NSApplication.shared.activate()
        }
        Task { @MainActor in
            await activeController.startManagingSharing()
        }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        guard let controller else {
            return true
        }
        if controller.sharing.setup.isOpen {
            setupWindow.show()
        } else {
            settingsDoor.open()
        }
        return false
    }

    func applicationWillTerminate(_: Notification) {
        runLock?.markQuit()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !didCompleteShutdown, let activeController = controller else {
            return .terminateNow
        }
        Task { @MainActor [weak self] in
            await activeController.shutdownForTermination()
            self?.didCompleteShutdown = true
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

enum HostAppBootstrap {
    static let enableNativeMagnifyEventsKey = "uk.co.comonad.vetro.host.enableNativeMagnifyEvents"
    static let onlyThisDisplayKey = "uk.co.comonad.vetro.host.onlyThisDisplay"
    static let blackScreensKey = "uk.co.comonad.vetro.host.blackScreens"

    static func isRunningUnderTests(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
    }

    @MainActor
    static func makeInitialController(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        liveDefaults: UserDefaults,
        identityStore: @autoclosure () -> HostIdentityStore = HostIdentityStore(),
        tailnetStateKeyStore: @autoclosure () -> HostTailnetStateKeyStore = HostTailnetStateKeyStore(),
        peerStore: @autoclosure () -> any PeerStore = KeychainPeerStore(),
        revokeMarkStore: @autoclosure () -> any RevokeMarkStore = HostRevokeMarks(),
        cloudflareConfigStore: @autoclosure () -> HostCloudflareConfigStore = HostCloudflareConfigStore(),
        downloadsDirectory: URL? = nil,
        remoteUpdateDriver: (any HostRemoteUpdateDriving)? = nil
    ) -> HostSessionController {
        if isRunningUnderTests(environment: environment) {
            return makeTestController(remoteUpdateDriver: remoteUpdateDriver)
        }
        let tailnetSettings = HostTailnetSettings(defaults: liveDefaults)
        let onlyThisDisplay = makeOnlyThisDisplay(defaults: liveDefaults)
        let blackScreens = makeBlackScreens(defaults: liveDefaults)
        let hiddenProcess = blackScreens?.hiddenProcess ?? HiddenProcess()
        let downloadsStaging = LocalDownloadsStaging(
            downloadsDirectory: downloadsDirectory,
            openPart: OpenPartNote(defaults: liveDefaults)
        )
        Task { await downloadsStaging.removeLeftoversOfACrash() }
        let gamepad = HostGamepadPort.live()
        let virtualMouse = HostMousePort.live()
        let virtualKeyboard = HostKeyboardPort.live()
        let layoutSnapshot = ASCIICapableLayoutSnapshot()
        let controller = HostSessionController(
            identityStore: identityStore().remembering(with: HostKeyMark(defaults: liveDefaults)),
            peerStore: peerStore(),
            revokeMarkStore: revokeMarkStore(),
            downloadsStaging: downloadsStaging,
            inputInjector: CGEventInjector(
                gamepad: gamepad,
                virtualMouse: virtualMouse,
                virtualKeyboard: virtualKeyboard,
                layoutMapProvider: { layoutSnapshot.map },
                keyLayoutProvider: { layoutSnapshot.keyLayout }
            ),
            enableNativeMagnifyEvents: liveDefaults.bool(forKey: Self.enableNativeMagnifyEventsKey),
            virtualDisplayManager: onlyThisDisplay.map { VetroDisplayManager(driver: $0) } ?? VetroDisplayManager(),
            windowGeometryChecker: SystemWindowGeometryChecker(hiddenProcess: hiddenProcess),
            hostTailnet: makeHostTailnet(stateKeyStore: tailnetStateKeyStore(), settings: tailnetSettings),
            tailnetSettings: tailnetSettings,
            sharingSettings: HostSharingSettings(defaults: liveDefaults),
            cloudflaredSupervisor: CloudflaredSupervisor(),
            cloudflareConfigStore: cloudflareConfigStore(),
            cloudflaredSignInProvisioner: CloudflaredSignInProvisioner(),
            productivityServices: makeProductivityServices(hiding: hiddenProcess),
            unlockServices: HostUnlockServices(
                settings: HostRemoteUnlockSettings(defaults: liveDefaults)
            ),
            agentHookServices: .live(defaults: liveDefaults),
            askServices: .live(defaults: liveDefaults),
            remoteUpdateDriver: remoteUpdateDriver,
            remoteUpdateRelaunchDefaults: liveDefaults,
            localProtocolFeatures: .v1Baseline.union(gamepad == nil ? [] : .directGamepad),
            onlyThisDisplay: onlyThisDisplay,
            blackScreens: blackScreens,
            openURL: { url in _ = NSWorkspace.shared.open(url) }
        )
        configureLiveServices(
            on: controller,
            defaults: liveDefaults,
            promptMouse: HostMousePort.live(),
            keys: layoutSnapshot
        )
        return controller
    }

    @MainActor
    private static func makeTestController(
        remoteUpdateDriver: (any HostRemoteUpdateDriving)?
    ) -> HostSessionController {
        HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            revokeMarkStore: InMemoryRevokeMarkStore(),
            virtualDisplayManager: PhysicalDisplayOnly(),
            tailnetSettings: .inMemory(),
            sharingSettings: .inMemory(),
            productivityServices: HostProductivityServices(
                gestureShortcutReader: MatchingSymbolicHotKeyReader()
            ),
            remoteUpdateDriver: remoteUpdateDriver
        )
    }

    @MainActor
    private static func configureLiveServices(
        on controller: HostSessionController,
        defaults: UserDefaults,
        promptMouse: (any VirtualMousePort)?,
        keys: ASCIICapableLayoutSnapshot
    ) {
        controller.history = NotificationHistory(defaults: defaults)
        controller.alerts = HostAlertState(services: .live(defaults: defaults))
        controller.macPromptFinder = SystemMacPromptFinder()
        controller.macPromptInspector = SystemMacPromptInspector(virtualMouse: promptMouse)
        controller.fieldLeave.appSwitch = .live
        controller.sharing.setup.services = .live()
        controller.sharing.screenServices = HostScreenServices(check: .live)
        AskScreen.owner.mac = controller
        keys.follow { [weak controller] layout in
            if let controller { controller.ask.services.shortcut.useLayout(layout, on: controller) }
        }
    }

    @MainActor
    static func makeOnlyThisDisplay(
        defaults: UserDefaults,
        helperURL: URL? = SystemLaunchAtStartupManager.keeperBundle?.executableURL
    ) -> OnlyThisDisplayDriver? {
        guard defaults.bool(forKey: onlyThisDisplayKey), let helperURL else {
            return nil
        }
        return OnlyThisDisplayDriver(screens: HelperMacScreensHold(executableURL: helperURL))
    }

    @MainActor
    static func makeBlackScreens(
        defaults: UserDefaults,
        helperURL: URL? = SystemLaunchAtStartupManager.keeperBundle?.executableURL
    ) -> HostBlackScreensServices? {
        guard defaults.bool(forKey: blackScreensKey), let helperURL else {
            return nil
        }
        return HostBlackScreensServices(
            holding: HelperBlackScreens(executableURL: helperURL),
            monitor: SystemLocalEventMonitor()
        )
    }

    @MainActor
    static func makeProductivityServices(hiding hiddenProcess: HiddenProcess) -> HostProductivityServices {
        let points = SystemPointPort(leavingOut: { hiddenProcess.contains($0) })
        return HostProductivityServices(
            frontmostAppObserver: SystemFrontmostApplicationObserver(hiddenProcess: hiddenProcess),
            gestureShortcutReader: SystemSymbolicHotKeyReader(),
            accessibilityPort: SystemAccessibilityPort(leavingOut: { hiddenProcess.contains($0) }),
            scrollPlacePort: points,
            windows: HostWindowServices(port: SystemWindowPort(leavingOut: { hiddenProcess.contains($0) })),
            pointPort: points
        )
    }

    static func makeHostTailnet(
        stateKeyStore: HostTailnetStateKeyStore,
        settings: HostTailnetSettings,
        driver: any TailnetNodeDriver = LiveTailnetNodeDriver(),
        deviceName: String = Host.current().localizedName ?? "Mac",
        supportDirectory: URL = .applicationSupportDirectory,
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "uk.co.comonad.vetro.host"
    ) -> HostTailnet? {
        guard let stateDirectory = try? HostTailnetStateKeyStore.stateDirectory(
                  in: supportDirectory,
                  bundleIdentifier: bundleIdentifier
              ),
              let stateKey = try? stateKeyStore.loadOrCreateKey()
        else {
            return nil
        }
        return HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: settings.nodeName ?? .vetroNode(deviceName: deviceName),
                stateDirectory: stateDirectory,
                stateKey: stateKey
            ),
            renewStateKey: { try stateKeyStore.replaceKey() }
        )
    }

    static func holdRunLock(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundleIdentifier: String? = Bundle.main.bundleIdentifier
    ) -> HostRunLock? {
        guard !isRunningUnderTests(environment: environment), let bundleIdentifier else {
            return nil
        }
        return HostRunLock.hold(at: HostRunLock.defaultURL(bundleIdentifier: bundleIdentifier))
    }

    static func takeRouteAtLaunch(from settings: HostSharingSettings, hasScreen: Bool) -> HostSettingsRoute? {
        let place = settings.returnPlace
        settings.setReturnPlace(nil)
        guard !isHostSetupOpen(saved: settings.setupProgress, wish: settings.wish) else {
            return nil
        }
        return switch place {
        case .pairDevice: .pairDevice
        case .permissions: hasScreen ? HostSettingsRoute(.screenRecording) : nil
        case nil: nil
        }
    }

    static func isOnWritableVolume(bundleURL: URL = Bundle.main.bundleURL) -> Bool {
        (try? bundleURL.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == false
    }

    @MainActor
    static func makeInitialUpdateController(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        userDefaults: UserDefaults? = .standard
    ) -> SparkleHostUpdateController {
        let runningTests = isRunningUnderTests(environment: environment)
        let releaseVersion = HostReleaseVersion.from(infoDictionary: infoDictionary)
        let availability = HostUpdatePolicy.parseUpdateConfiguration(
            infoDictionary: infoDictionary,
            isRunningUnderTests: runningTests
        )
        return SparkleHostUpdateController(
            currentVersion: releaseVersion,
            availability: availability,
            defaultIncludesBeta: releaseVersion.isPrerelease,
            userDefaults: runningTests ? nil : userDefaults
        )
    }

    @MainActor
    static func makeInitialLifecycleStore(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        userDefaults: UserDefaults? = .standard,
        updateController: (any HostUpdateControlling)? = nil
    ) -> HostAppLifecycleStore {
        let runningTests = isRunningUnderTests(environment: environment)
        let releaseVersion = HostReleaseVersion.from(infoDictionary: infoDictionary)
        let updater: any HostUpdateControlling = updateController ?? makeInitialUpdateController(
            environment: environment,
            infoDictionary: infoDictionary,
            userDefaults: userDefaults
        )
        let startupManager: any HostLaunchAtStartupManaging = runningTests
            ? InertLaunchAtStartupManager()
            : SystemLaunchAtStartupManager()
        return HostAppLifecycleStore(
            releaseVersion: releaseVersion,
            updateController: updater,
            launchAtStartupManager: startupManager
        )
    }
}

@main
struct VetroHostApp: App {
    @NSApplicationDelegateAdaptor(HostApplicationDelegate.self) private var appDelegate
    @State private var controller: HostSessionController
    @State private var lifecycleStore: HostAppLifecycleStore
    private let badgeWindowController = SharingBadgeWindowController()
    private let signInApprovalPanel = SignInApprovalPanelController()
    private let biometricReconfirmPanel = BiometricReconfirmPanelController()
    private let opensSettingsAtLaunch: Bool

    init() {
        let runLock = HostAppBootstrap.holdRunLock()
        let initialUpdater = HostAppBootstrap.makeInitialUpdateController()
        let initialController = HostAppBootstrap.makeInitialController(
            liveDefaults: .standard,
            remoteUpdateDriver: initialUpdater
        )
        let initialLifecycle = HostAppBootstrap.makeInitialLifecycleStore(updateController: initialUpdater)
        _controller = State(initialValue: initialController)
        _lifecycleStore = State(initialValue: initialLifecycle)
        let routeAtLaunch = HostAppBootstrap.isRunningUnderTests(environment: ProcessInfo.processInfo.environment)
            ? nil
            : HostAppBootstrap.takeRouteAtLaunch(
                from: initialController.sharing.settings,
                hasScreen: initialController.screenRecordingChecker.isScreenRecordingGranted()
            )
        opensSettingsAtLaunch = routeAtLaunch != nil
        appDelegate.settingsDoor.route = routeAtLaunch ?? .remoteAccess
        appDelegate.opensSettingsAtLaunch = opensSettingsAtLaunch
        let setupWindow = appDelegate.setupWindow
        initialController.sharing.setup.services.showWindow = { setupWindow.show() }
        initialController.sharing.setup.services.stepAside = { setupWindow.stepAside() }
        appDelegate.lifecycleStore = initialLifecycle
        let badge = badgeWindowController
        initialController.setSharingBadgeObserver { [weak initialController] visible, isViewOnly in
            badge.update(
                visible: visible,
                isViewOnly: isViewOnly,
                hasPhoneMicrophone: initialController?.isPhoneMicrophoneOn == true
            )
        }
        signInApprovalPanel.follow(initialController)
        biometricReconfirmPanel.follow(initialController)
        appDelegate.runLock = runLock
        appDelegate.controller = initialController
    }

    var body: some Scene {
        @Bindable var door = appDelegate.settingsDoor
        MenuBarExtra {
            HostMenuBarView(
                controller: controller,
                lifecycleStore: lifecycleStore,
                settingsRoute: $door.route
            )
        } label: {
            HostMenuBarLabel(controller: controller, door: door)
        }
        .menuBarExtraStyle(.window)

        Window("Vetro for Mac Settings", id: HostSettingsView.windowID) {
            HostSettingsView(controller: controller, lifecycleStore: lifecycleStore, route: $door.route)
        }
        .defaultSize(width: 880, height: 680)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(opensSettingsAtLaunch ? .presented : .suppressed)
        .restorationBehavior(.disabled)
    }
}
