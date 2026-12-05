import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import TailnetLive
import TransportCore

#if DEBUG
    private struct UITestBiometricAuthPort: BiometricAuthPort {
        func canEvaluateBiometrics() -> Bool {
            true
        }

        func authenticate(reason _: String) async -> BiometricAuthOutcome {
            .authenticated
        }
    }
#endif

enum ClientAppBootstrap {
    static let privacySnapshotUITestArgument = "--vetro-ui-test-privacy-snapshot"
    static let privacySnapshotLockDisabledArgument = "--vetro-ui-test-lock-disabled"

    static func isRunningUnderTests(environment: [String: String]) -> Bool {
        environment["XCTestConfigurationFilePath"] != nil
            || environment["XCTestBundlePath"] != nil
            || environment["XCTestSessionIdentifier"] != nil
    }

    static func isPrivacySnapshotUITest(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        #if DEBUG
            arguments.contains(privacySnapshotUITestArgument)
        #else
            false
        #endif
    }

    @MainActor
    static func makeInitialStore(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        arguments: [String] = ProcessInfo.processInfo.arguments
    ) -> WorkspaceStore {
        #if DEBUG
            if isPrivacySnapshotUITest(arguments: arguments) {
                let memoryBackend = InMemoryClientKeychainBackend()
                let lockController = FaceIDLockController(
                    authPort: UITestBiometricAuthPort(),
                    preferences: InMemoryClientPreferenceBackend()
                )
                if !arguments.contains(privacySnapshotLockDisabledArgument) {
                    lockController.setLockEnabled(true)
                }
                let store = WorkspaceStore(
                    hostStore: PairedHostStore(backend: memoryBackend),
                    identityStore: ClientIdentityStore(backend: memoryBackend),
                    groupStore: DeviceGroupStore(backend: memoryBackend),
                    entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                    faceIDLockController: lockController,
                    enableBonjour: false,
                    networkPathMonitor: nil
                )
                let display = DisplayDescriptor(id: 1, name: "Studio", width: 320, height: 180, scaleFactor: 2)
                store.connectionState = .connected(
                    hostName: "Snapshot Mac",
                    displays: [display],
                    hostInputEnabled: true
                )
                return store
            }
        #endif
        if isRunningUnderTests(environment: environment) {
            let memoryBackend = InMemoryClientKeychainBackend()
            return WorkspaceStore(
                hostStore: PairedHostStore(backend: memoryBackend),
                identityStore: ClientIdentityStore(backend: memoryBackend),
                groupStore: DeviceGroupStore(backend: memoryBackend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: FaceIDLockController(preferences: InMemoryClientPreferenceBackend()),
                enableBonjour: false,
                networkPathMonitor: nil
            )
        }
        let tailnetSettings = ClientTailnetSettings()
        return WorkspaceStore(
            clientTailnet: makeClientTailnet(settings: tailnetSettings),
            tailnetSettings: tailnetSettings
        )
    }

    @MainActor
    static func makeClientTailnet(settings: ClientTailnetSettings) -> ClientTailnet? {
        let configuration: TailnetNodeConfiguration
        do {
            configuration = try TailnetNodeConfiguration(
                nodeName: settings.nodeName ?? .vetroNode(deviceName: ClientTailnetSettings.deviceModelName()),
                stateDirectory: ClientTailnetStateKeyStore.stateDirectory(),
                stateKey: ClientTailnetStateKeyStore().loadOrCreateKey()
            )
        } catch {
            return nil
        }
        return ClientTailnet(driver: LiveTailnetNodeDriver(), configuration: configuration)
    }
}

@main
struct VetroClientApp: App {
    @State private var store: WorkspaceStore
    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
        private let showPrivacySnapshotSentinel: Bool
    #endif

    init() {
        _store = State(initialValue: ClientAppBootstrap.makeInitialStore())
        #if DEBUG
            showPrivacySnapshotSentinel = ClientAppBootstrap.isPrivacySnapshotUITest()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
                WorkspaceRootView(
                    store: store,
                    showPrivacySnapshotSentinel: showPrivacySnapshotSentinel
                )
                .onChange(of: scenePhase) { _, nextPhase in
                    _ = store.applyScenePhaseChangeSynchronously(nextPhase)
                }
            #else
                WorkspaceRootView(store: store)
                    .onChange(of: scenePhase) { _, nextPhase in
                        _ = store.applyScenePhaseChangeSynchronously(nextPhase)
                    }
            #endif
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
