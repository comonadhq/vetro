import AppKit
import CapturePipeline
import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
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
    static func isRunningUnderTests(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
    }

    @MainActor
    static func makeInitialController(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        identityStore: @autoclosure () -> HostIdentityStore = HostIdentityStore()
    ) -> HostSessionController {
        if isRunningUnderTests(environment: environment) {
            return HostSessionController(
                hostStaticKey: NoisePrivateKey(),
                enableBonjour: false,
                peerStore: InMemoryPeerStore(),
                virtualDisplayManager: PhysicalDisplayOnly()
            )
        }
        let systemTailscale = SystemTailscaleLocalAPIClient()
        return HostSessionController(
            identityStore: identityStore(),
            virtualDisplayManager: VetroDisplayManager(),
            tailnetPeerVerifier: systemTailscale,
            tailnetSelfStatusSource: systemTailscale,
            cloudflaredSupervisor: CloudflaredSupervisor(),
            cloudflareConfigStore: HostCloudflareConfigStore()
        )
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

    init() {
        let initialController = HostAppBootstrap.makeInitialController()
        let initialLifecycle = HostAppBootstrap.makeInitialLifecycleStore()
        _controller = State(initialValue: initialController)
        _lifecycleStore = State(initialValue: initialLifecycle)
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
