import CoreProtocol
import SwiftUI

@main
struct VetroClientApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 12) {
                Text("Vetro")
                    .font(.largeTitle)
                Text(ClientRuntimeInfo.statusSummary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }
}

enum ClientRuntimeInfo {
    static var entitlementMode: EntitlementMode {
        EntitlementMode.buildDefault
    }

    static var statusSummary: String {
        switch entitlementMode {
        case .selfBuilt:
            "Self-built client ready"
        case .storeKitManaged:
            "Client ready"
        }
    }
}
