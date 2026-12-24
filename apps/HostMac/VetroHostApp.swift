import AppKit
import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import TailnetLive
import TransportCore
import VirtualDisplayRuntime

@MainActor
final class HostApplicationDelegate: NSObject, NSApplicationDelegate {
    var environment: [String: String] = ProcessInfo.processInfo.environment
    weak var controller: HostSessionController? {
        didSet {
            triggerPendingUpdateRelaunchResumeIfReady()
        }
    }

    private var didFinishLaunching = false
    private var didTriggerUpdateRelaunchResume = false
    private var didCompleteShutdown = false

    func applicationDidFinishLaunching(_: Notification) {
        didFinishLaunching = true
        triggerPendingUpdateRelaunchResumeIfReady()
    }

    private func triggerPendingUpdateRelaunchResumeIfReady() {
        guard didFinishLaunching,
              !didTriggerUpdateRelaunchResume,
              !HostAppBootstrap.isRunningUnderTests(environment: environment),
              let activeController = controller
        else {
            return
        }
        didTriggerUpdateRelaunchResume = true
        Task { @MainActor in
            _ = await activeController.resumeHostingAfterUpdateRelaunchIfNeeded()
        }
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
    static let remoteSetupOfferedKey = "didOfferRemoteSetup"
    static let enableNativeMagnifyEventsKey = "uk.co.comonad.vetro.host.enableNativeMagnifyEvents"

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
        remoteUpdateDriver: (any HostRemoteUpdateDriving)? = nil
    ) -> HostSessionController {
        if isRunningUnderTests(environment: environment) {
            return HostSessionController(
                hostStaticKey: NoisePrivateKey(),
                enableBonjour: false,
                peerStore: InMemoryPeerStore(),
                revokeMarkStore: InMemoryRevokeMarkStore(),
                virtualDisplayManager: PhysicalDisplayOnly(),
                tailnetSettings: .inMemory(),
                productivityServices: HostProductivityServices(
                    gestureShortcutReader: MatchingSymbolicHotKeyReader()
                ),
                remoteUpdateDriver: remoteUpdateDriver
            )
        }
        let tailnetSettings = HostTailnetSettings(defaults: liveDefaults)
        return HostSessionController(
            identityStore: identityStore(),
            peerStore: peerStore(),
            revokeMarkStore: revokeMarkStore(),
            enableNativeMagnifyEvents: liveDefaults.bool(forKey: Self.enableNativeMagnifyEventsKey),
            virtualDisplayManager: VetroDisplayManager(),
            hostTailnet: makeHostTailnet(stateKeyStore: tailnetStateKeyStore(), settings: tailnetSettings),
            tailnetSettings: tailnetSettings,
            cloudflaredSupervisor: CloudflaredSupervisor(),
            cloudflareConfigStore: cloudflareConfigStore(),
            cloudflaredSignInProvisioner: CloudflaredSignInProvisioner(),
            productivityServices: HostProductivityServices(
                gestureShortcutReader: SystemSymbolicHotKeyReader()
            ),
            unlockServices: HostUnlockServices(
                settings: HostRemoteUnlockSettings(defaults: liveDefaults)
            ),
            remoteUpdateDriver: remoteUpdateDriver,
            remoteUpdateRelaunchDefaults: liveDefaults,
            openURL: { url in _ = NSWorkspace.shared.open(url) }
        )
    }

    static func makeHostTailnet(
        stateKeyStore: HostTailnetStateKeyStore,
        settings: HostTailnetSettings,
        driver: any TailnetNodeDriver = LiveTailnetNodeDriver(),
        deviceName: String = Host.current().localizedName ?? "Mac",
        bundleIdentifier: String = Bundle.main.bundleIdentifier ?? "uk.co.comonad.vetro.host"
    ) -> HostTailnet? {
        guard let stateKey = try? stateKeyStore.loadOrCreateKey(),
              let supportDirectory = FileManager.default.urls(
                  for: .applicationSupportDirectory,
                  in: .userDomainMask
              ).first
        else {
            return nil
        }
        let stateDirectory = supportDirectory
            .appendingPathComponent(bundleIdentifier, isDirectory: true)
            .appendingPathComponent("tailnet", isDirectory: true)
        return HostTailnet(
            driver: driver,
            configuration: TailnetNodeConfiguration(
                nodeName: settings.nodeName ?? .vetroNode(deviceName: deviceName),
                stateDirectory: stateDirectory,
                stateKey: stateKey
            )
        )
    }

    @MainActor
    static func claimFirstLaunchRemoteSetup(
        for controller: HostSessionController,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        userDefaults: UserDefaults = .standard
    ) -> Bool {
        guard !isRunningUnderTests(environment: environment),
              !controller.hasSavedRemoteRoute,
              !userDefaults.bool(forKey: remoteSetupOfferedKey)
        else {
            return false
        }
        userDefaults.set(true, forKey: remoteSetupOfferedKey)
        return true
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
    @State private var settingsRoute: HostSettingsRoute
    private let badgeWindowController = SharingBadgeWindowController()
    private let signInApprovalPanel = SignInApprovalPanelController()
    private let settingsLaunchPane: HostSettingsPane?

    init() {
        let initialUpdater = HostAppBootstrap.makeInitialUpdateController()
        let initialController = HostAppBootstrap.makeInitialController(
            liveDefaults: .standard,
            remoteUpdateDriver: initialUpdater
        )
        let initialLifecycle = HostAppBootstrap.makeInitialLifecycleStore(updateController: initialUpdater)
        let launchPane = HostSettingsPane.firstLaunchPane(for: initialController)
        _controller = State(initialValue: initialController)
        _lifecycleStore = State(initialValue: initialLifecycle)
        _settingsRoute = State(initialValue: HostSettingsRoute(pane: launchPane ?? .remoteAccess))
        settingsLaunchPane = launchPane
        let badge = badgeWindowController
        initialController.setSharingBadgeObserver { visible, isViewOnly in
            badge.update(visible: visible, isViewOnly: isViewOnly)
        }
        signInApprovalPanel.follow(initialController)
        appDelegate.controller = initialController
        if !HostAppBootstrap.isRunningUnderTests(environment: ProcessInfo.processInfo.environment) {
            Task.detached(priority: .utility) { CloudflaredSignInProvisioner.removeStaleStagingDirectories() }
        }
    }

    var body: some Scene {
        MenuBarExtra(
            "Vetro for Mac",
            systemImage: controller.isSharingBadgeVisible ? "record.circle.fill" : "desktopcomputer"
        ) {
            HostMenuBarView(
                controller: controller,
                version: lifecycleStore.versionDisplayString,
                settingsRoute: $settingsRoute
            )
        }
        .menuBarExtraStyle(.window)

        Window("Vetro for Mac Settings", id: HostSettingsView.windowID) {
            HostSettingsView(controller: controller, lifecycleStore: lifecycleStore, route: $settingsRoute)
        }
        .defaultSize(width: 880, height: 680)
        .windowResizability(.contentMinSize)
        .defaultLaunchBehavior(settingsLaunchPane == nil ? .suppressed : .presented)
        .restorationBehavior(.disabled)
    }
}

enum HostRuntimeInfo {
    static var entitlementMode: EntitlementMode {
        EntitlementMode.buildDefault
    }

    static var statusSummary: String {
        switch entitlementMode {
        case .selfBuilt:
            "Self-built host ready"
        case .storeKitManaged:
            "Host ready"
        }
    }
}
