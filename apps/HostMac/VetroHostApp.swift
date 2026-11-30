import CoreProtocol
import SwiftUI

@main
struct VetroHostApp: App {
    var body: some Scene {
        MenuBarExtra("Vetro Host", systemImage: "desktopcomputer") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Vetro Host")
                    .font(.headline)
                Text(HostRuntimeInfo.statusSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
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
