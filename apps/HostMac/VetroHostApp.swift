import CoreProtocol
import CryptoNoise
import SwiftUI

@main
struct VetroHostApp: App {
    @State private var controller: HostSessionController
    private let badgeWindowController = SharingBadgeWindowController()

    init() {
        let hostKey = (try? HostIdentityStore().loadOrCreateStaticKey()) ?? NoisePrivateKey()
        let initialController = HostSessionController(hostStaticKey: hostKey)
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
