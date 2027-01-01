import CoreProtocol
import Foundation
import NetworkAdapters
import SwiftUI
import TailnetLive
import TransportCore
import UIKit

#if DEBUG
    private actor UITestBiometricAuthPort: BiometricAuthPort {
        private var isFirstPrompt = true

        nonisolated func canEvaluateBiometrics() -> Bool {
            true
        }

        func authenticate(reason _: String) async -> BiometricAuthOutcome {
            defer { isFirstPrompt = false }
            return isFirstPrompt ? .cancelled : .authenticated
        }
    }
#endif

enum ClientAppBootstrap {
    #if DEBUG
        static let privacySnapshotUITestArgument = "--vetro-ui-test-privacy-snapshot"
        static let privacySnapshotLockDisabledArgument = "--vetro-ui-test-lock-disabled"
        static let pairedMacUITestArgument = "--vetro-ui-test-paired-mac"
        static let coldLaunchLockedUITestArgument = "--vetro-ui-test-cold-launch-locked"

        static func isRunningUnderTests(environment: [String: String]) -> Bool {
            environment["XCTestConfigurationFilePath"] != nil
                || environment["XCTestBundlePath"] != nil
                || environment["XCTestSessionIdentifier"] != nil
        }

        static func isPrivacySnapshotUITest(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
            arguments.contains(privacySnapshotUITestArgument)
        }

        static func galleryLaunch(arguments: [String] = ProcessInfo.processInfo.arguments) -> ClientGalleryLaunch? {
            guard let screen = argumentValue(after: "--vetro-ui-test-screen", in: arguments)
                .flatMap(ClientScreen.init(rawValue:))
            else {
                return nil
            }
            let isDark = argumentValue(after: "--vetro-ui-test-appearance", in: arguments) == "dark"
            return ClientGalleryLaunch(screen: screen, colorScheme: isDark ? .dark : .light)
        }

        private static func argumentValue(after flag: String, in arguments: [String]) -> String? {
            guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1) else {
                return nil
            }
            return arguments[index + 1]
        }

        @MainActor
        static func makeInitialStore(
            environment: [String: String] = ProcessInfo.processInfo.environment,
            arguments: [String] = ProcessInfo.processInfo.arguments
        ) -> WorkspaceStore {
            if galleryLaunch(arguments: arguments) != nil {
                return makeInMemoryStore()
            }
            if arguments.contains(coldLaunchLockedUITestArgument) {
                return makeColdLaunchLockedUITestStore()
            }
            if isPrivacySnapshotUITest(arguments: arguments) {
                let memoryBackend = InMemoryClientKeychainBackend()
                let lockController = FaceIDLockController(
                    authPort: UITestBiometricAuthPort(),
                    preferences: InMemoryClientPreferenceBackend()
                )
                if !arguments.contains(privacySnapshotLockDisabledArgument) {
                    lockController.saveLockEnabled(true)
                }
                if arguments.contains(pairedMacUITestArgument) {
                    savePairedMac(named: "Snapshot Mac", in: memoryBackend)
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
            if isRunningUnderTests(environment: environment) {
                return makeInMemoryStore()
            }
            return makeLiveStore()
        }

        @MainActor
        private static func makeInMemoryStore() -> WorkspaceStore {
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

        private static func savePairedMac(named name: String, in backend: InMemoryClientKeychainBackend) {
            let host = PairedHostRecord(
                hostName: name,
                publicKeyHex: String(repeating: "a", count: 64),
                endpoints: ["lan://192.168.1.24:47800"],
                pairedAtUnixSeconds: 1_796_558_400,
                lastConnectedAtUnixSeconds: nil
            )
            if let encoded = try? JSONEncoder().encode([host]) {
                try? backend.writeData(
                    encoded,
                    service: PairedHostStore.defaultService,
                    account: PairedHostStore.defaultAccount
                )
            }
        }

        @MainActor
        private static func makeColdLaunchLockedUITestStore() -> WorkspaceStore {
            let memoryBackend = InMemoryClientKeychainBackend()
            savePairedMac(named: "Secret Studio Mac", in: memoryBackend)
            let preferences = InMemoryClientPreferenceBackend()
            preferences.set(true, forKey: FaceIDLockController.preferenceKey)
            let lockController = FaceIDLockController(
                authPort: UITestBiometricAuthPort(),
                preferences: preferences
            )
            let store = WorkspaceStore(
                hostStore: PairedHostStore(backend: memoryBackend),
                identityStore: ClientIdentityStore(backend: memoryBackend),
                groupStore: DeviceGroupStore(backend: memoryBackend),
                entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
                faceIDLockController: lockController,
                enableBonjour: false,
                networkPathMonitor: nil
            )
            store.lastErrorMessage = "Secret banner error"
            return store
        }
    #else
        @MainActor
        static func makeInitialStore() -> WorkspaceStore {
            makeLiveStore()
        }
    #endif

    @MainActor
    private static func makeLiveStore() -> WorkspaceStore {
        let tailnetSettings = ClientTailnetSettings()
        let store = WorkspaceStore(
            faceIDLockController: FaceIDLockController(initialSceneState: .inactive),
            clientTailnet: makeClientTailnet(settings: tailnetSettings),
            tailnetSettings: tailnetSettings,
            initialSceneActive: false
        )
        store.history = NotificationHistory(defaults: .standard)
        store.connectionActivity = ConnectionActivityController()
        #if !DEBUG
            store.alertDelivery = CloudAlertDelivery(store: store)
        #endif
        store.registerForOSSurfaceLaunches()
        return store
    }

    @MainActor
    static func makeClientTailnet(
        settings: ClientTailnetSettings,
        stateKeyStore: ClientTailnetStateKeyStore = ClientTailnetStateKeyStore(),
        driver: any TailnetNodeDriver = LiveTailnetNodeDriver(),
        stateDirectory: () throws -> URL = { try ClientTailnetStateKeyStore.stateDirectory() }
    ) -> ClientTailnet? {
        let configuration: TailnetNodeConfiguration
        do {
            configuration = try TailnetNodeConfiguration(
                nodeName: settings.nodeName ?? .vetroNode(deviceName: ClientTailnetSettings.deviceModelName()),
                stateDirectory: stateDirectory(),
                stateKey: stateKeyStore.loadOrCreateKey()
            )
        } catch {
            return nil
        }
        return ClientTailnet(driver: driver, configuration: configuration) {
            try stateKeyStore.replaceKey()
        }
    }
}

@main
struct VetroClientApp: App {
    @UIApplicationDelegateAdaptor private var orientation: OrientationDelegate
    @State private var store: WorkspaceStore
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(ClientAppearancePreference.storageKey) private var appearanceRawValue = ClientAppearancePreference
        .system.rawValue
    #if DEBUG
        private let showPrivacySnapshotSentinel: Bool
        private let galleryLaunch: ClientGalleryLaunch?
    #endif

    private var preferredAppearance: ColorScheme? {
        (ClientAppearancePreference(rawValue: appearanceRawValue) ?? .system).colorScheme
    }

    init() {
        WorkspaceStore.deleteOldTransferFiles()
        _store = State(initialValue: ClientAppBootstrap.makeInitialStore())
        #if DEBUG
            showPrivacySnapshotSentinel = ClientAppBootstrap.isPrivacySnapshotUITest()
            galleryLaunch = ClientAppBootstrap.galleryLaunch()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
                if let galleryLaunch {
                    ClientScreenGallery(screen: galleryLaunch.screen)
                        .preferredColorScheme(galleryLaunch.colorScheme)
                } else {
                    WorkspaceRootView(store: store, observesHardwareInput: !showPrivacySnapshotSentinel)
                        .showingPrivacySnapshotSentinel(showPrivacySnapshotSentinel)
                        .preferredColorScheme(preferredAppearance)
                        .onOpenURL { url in
                            Task { await store.handleOpenedURL(url) }
                        }
                        .onChange(of: scenePhase, initial: !showPrivacySnapshotSentinel) { _, nextPhase in
                            _ = store.applyScenePhaseChangeSynchronously(nextPhase)
                        }
                        .onReceive(
                            NotificationCenter.default.publisher(
                                for: UIApplication.protectedDataWillBecomeUnavailableNotification
                            )
                        ) { _ in
                            store.handleProtectedDataWillBecomeUnavailable()
                        }
                }
            #else
                WorkspaceRootView(store: store, observesHardwareInput: true)
                    .preferredColorScheme(preferredAppearance)
                    .onOpenURL { url in
                        Task { await store.handleOpenedURL(url) }
                    }
                    .onChange(of: scenePhase, initial: true) { _, nextPhase in
                        _ = store.applyScenePhaseChangeSynchronously(nextPhase)
                    }
                    .onReceive(
                        NotificationCenter.default.publisher(
                            for: UIApplication.protectedDataWillBecomeUnavailableNotification
                        )
                    ) { _ in
                        store.handleProtectedDataWillBecomeUnavailable()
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
        #if VETRO_DISABLE_BILLING
            "Self-built client ready"
        #else
            String(localized: "Ready")
        #endif
    }
}
