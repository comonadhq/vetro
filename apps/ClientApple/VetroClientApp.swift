import CoreProtocol
import Foundation
import SwiftUI

enum ClientAppBootstrap {
    static func isRunningUnderTests(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
    }

    @MainActor
    static func makeInitialStore(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> WorkspaceStore {
        if isRunningUnderTests(environment: environment) {
            let memoryBackend = InMemoryClientKeychainBackend()
            return WorkspaceStore(
                hostStore: PairedHostStore(backend: memoryBackend),
                identityStore: ClientIdentityStore(backend: memoryBackend),
                groupStore: DeviceGroupStore(backend: memoryBackend),
                entitlementAdapter: StoreKitEntitlementAdapter(cacheBackend: memoryBackend),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false
            )
        }
        return WorkspaceStore()
    }
}

@main
struct VetroClientApp: App {
    @State private var store: WorkspaceStore
    @Environment(\.scenePhase) private var scenePhase

    init() {
        _store = State(initialValue: ClientAppBootstrap.makeInitialStore())
    }

    var body: some Scene {
        WindowGroup {
            WorkspaceRootView(store: store)
                .onChange(of: scenePhase) { _, nextPhase in
                    Task {
                        await store.handleScenePhaseChange(nextPhase)
                    }
                }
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
