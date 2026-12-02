import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI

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
                peerStore: InMemoryPeerStore()
            )
        }
        return HostSessionController(
            identityStore: identityStore(),
            tailscaleLocalAPIClient: SystemTailscaleLocalAPIClient()
        )
    }
}

@main
struct VetroHostApp: App {
    @State private var controller: HostSessionController
    private let badgeWindowController = SharingBadgeWindowController()

    init() {
        let initialController = HostAppBootstrap.makeInitialController()
        _controller = State(initialValue: initialController)
        let badge = badgeWindowController
        initialController.setSharingBadgeObserver { visible, isViewOnly in
            badge.update(visible: visible, isViewOnly: isViewOnly)
        }
    }

    var body: some Scene {
        MenuBarExtra(
            "Vetro Host",
            systemImage: controller.isSharingBadgeVisible ? "record.circle.fill" : "desktopcomputer"
        ) {
            HostMenuBarView(controller: controller)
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
