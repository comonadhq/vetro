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
    weak var controller: HostSessionController?
    private var didCompleteShutdown = false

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

    static func isRunningUnderTests(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
    }

    @MainActor
    static func makeInitialController(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        identityStore: @autoclosure () -> HostIdentityStore = HostIdentityStore(),
        tailnetStateKeyStore: @autoclosure () -> HostTailnetStateKeyStore = HostTailnetStateKeyStore()
    ) -> HostSessionController {
        if isRunningUnderTests(environment: environment) {
            return HostSessionController(
                hostStaticKey: NoisePrivateKey(),
                enableBonjour: false,
                peerStore: InMemoryPeerStore(),
                virtualDisplayManager: PhysicalDisplayOnly()
            )
        }
        return HostSessionController(
            identityStore: identityStore(),
            virtualDisplayManager: VetroDisplayManager(),
            hostTailnet: makeHostTailnet(stateKeyStore: tailnetStateKeyStore()),
            cloudflaredSupervisor: CloudflaredSupervisor(),
            cloudflareConfigStore: HostCloudflareConfigStore(),
            openURL: { url in _ = NSWorkspace.shared.open(url) }
        )
    }

    static func makeHostTailnet(
        stateKeyStore: HostTailnetStateKeyStore,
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
            driver: LiveTailnetNodeDriver(),
            configuration: TailnetNodeConfiguration(
                nodeName: .vetroNode(deviceName: deviceName),
                stateDirectory: stateDirectory,
                stateKey: stateKey
            )
        )
    }

    static func claimFirstLaunchRemoteSetup(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        userDefaults: UserDefaults = .standard,
        hasRemoteRoute: Bool
    ) -> Bool {
        guard !isRunningUnderTests(environment: environment),
              !hasRemoteRoute,
              !userDefaults.bool(forKey: remoteSetupOfferedKey)
        else {
            return false
        }
        userDefaults.set(true, forKey: remoteSetupOfferedKey)
        return true
    }

    @MainActor
    static func makeInitialLifecycleStore(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary,
        userDefaults: UserDefaults? = .standard
    ) -> HostAppLifecycleStore {
        let runningTests = isRunningUnderTests(environment: environment)
        let releaseVersion = HostReleaseVersion.from(infoDictionary: infoDictionary)
        let availability = HostUpdatePolicy.parseUpdateConfiguration(
            infoDictionary: infoDictionary,
            isRunningUnderTests: runningTests
        )
        let updater = SparkleHostUpdateController(
            availability: availability,
            defaultIncludesBeta: releaseVersion.isPrerelease,
            userDefaults: runningTests ? nil : userDefaults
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
    private let presentsRemoteSetupAtLaunch: Bool

    init() {
        let initialController = HostAppBootstrap.makeInitialController()
        let initialLifecycle = HostAppBootstrap.makeInitialLifecycleStore()
        _controller = State(initialValue: initialController)
        _lifecycleStore = State(initialValue: initialLifecycle)
        presentsRemoteSetupAtLaunch = HostAppBootstrap.claimFirstLaunchRemoteSetup(
            hasRemoteRoute: initialController.tailscaleRoute != nil
                || initialController.cloudflareState.activeRoute != nil
        )
        let badge = badgeWindowController
        initialController.setSharingBadgeObserver { visible, isViewOnly in
            badge.update(visible: visible, isViewOnly: isViewOnly)
        }
        appDelegate.controller = initialController
    }

    var body: some Scene {
        MenuBarExtra(
            "Vetro Host",
            systemImage: controller.isSharingBadgeVisible ? "record.circle.fill" : "desktopcomputer"
        ) {
            HostMenuBarView(controller: controller, lifecycleStore: lifecycleStore)
        }
        .menuBarExtraStyle(.window)

        Window("Remote Setup", id: RemoteSetupView.windowID) {
            RemoteSetupView(controller: controller)
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(presentsRemoteSetupAtLaunch ? .presented : .suppressed)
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
