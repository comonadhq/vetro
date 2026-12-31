import AccessibilityReader
import CoreProtocol
import Foundation
import NetworkAdapters
import Testing
@testable import VetroHost

struct VetroHostSmokeTests {
    @Test
    func hostEntitlementMatchesBuildConfiguration() {
        #if VETRO_DISABLE_BILLING
            #expect(EntitlementMode.buildDefault == .selfBuilt)
        #else
            #expect(EntitlementMode.buildDefault == .storeKitManaged)
        #endif
    }

    @Test("VetroHost bundle includes macOS release icon and menu-bar metadata [control:host-release-metadata]")
    func hostBundleMeetsReleaseMetadataRequirements() throws {
        let infoURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        let rawData = try Data(contentsOf: infoURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: rawData, format: nil) as? [String: Any]
        )

        #expect(plist["CFBundleIdentifier"] as? String == "uk.co.comonad.vetro.host")
        #expect(plist["CFBundleDisplayName"] as? String == "Vetro for Mac")
        #expect(plist["CFBundleExecutable"] as? String == "VetroHost")
        #expect(plist["CFBundleShortVersionString"] as? String == "0.2.0")
        #expect(plist["CFBundleIconName"] as? String == "AppIcon")
        #expect(plist["LSUIElement"] as? Bool == true)
        #expect(plist["LSApplicationCategoryType"] as? String == "public.app-category.utilities")
        #expect(plist["NSBonjourServices"] as? [String] == ["_vetro._udp"])
        #expect((plist["NSLocalNetworkUsageDescription"] as? String)?.contains("Vetro for Mac") == true)
        #expect((plist["NSDownloadsFolderUsageDescription"] as? String)?.contains("Downloads") == true)
        #expect(plist["SUEnableAutomaticChecks"] as? Bool == true)
        let feedURL = (plist["SUFeedURL"] as? String) ?? ""
        let publicKey = (plist["SUPublicEDKey"] as? String) ?? ""
        #if VETRO_DISABLE_BILLING
            #expect(feedURL.isEmpty)
            #expect(publicKey.isEmpty)
        #else
            #expect(feedURL == "https://vetro.comonad.co.uk/appcast.xml")
        #endif
        let sparkleFrameworkURL = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Frameworks/Sparkle.framework")
        #expect(FileManager.default.fileExists(atPath: sparkleFrameworkURL.path))
    }

    @Test("Test-host bootstrap uses no Keychain, no Tailnet Node and no stored sign-in [control:host-test-defaults]")
    @MainActor
    func hostBootstrapSkipsSystemKeychainIdentityStore() throws {
        let failingBackend = StubIdentityKeychainBackend()
        failingBackend.setFailError(.peerPersistenceFailed("must not touch Keychain during tests"))
        let seededCloudflareBackend = StubIdentityKeychainBackend()
        let seededCloudflareStore = HostCloudflareConfigStore(backend: seededCloudflareBackend)
        try seededCloudflareStore.save(
            config: HostCloudflareNamedConfig(hostname: "mac.example.com"),
            tunnelToken: sampleTunnelToken("stub")
        )
        try withPrivateTestDefaults(prefix: "uk.co.comonad.vetro.host.test-host") { liveDefaults in
            HostTailnetSettings(defaults: liveDefaults).setHasStoredSignIn(true)
            var testCounts = StoreEvaluationCounts()
            let testController = HostAppBootstrap.makeInitialController(
                environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
                liveDefaults: liveDefaults,
                identityStore: testCounts.makeIdentity(backend: failingBackend),
                tailnetStateKeyStore: testCounts.makeTailnet(backend: failingBackend),
                peerStore: testCounts.makePeers(backend: failingBackend),
                revokeMarkStore: testCounts.makeRevokes(backend: failingBackend),
                cloudflareConfigStore: testCounts.makeCloudflare(backend: failingBackend)
            )
            #expect(testCounts == StoreEvaluationCounts())
            #expect(testController.identityStore == nil)
            #expect(testController.peerStore is InMemoryPeerStore)
            #expect(testController.revokeMarkStore is InMemoryRevokeMarkStore)
            #expect(testController.hostPublicKey != nil)
            #expect(testController.lastErrorMessage == nil)
            #expect(testController.hostTailnet == nil)
            #expect(testController.cloudflareConfigStore == nil)
            #expect(testController.cloudflareState.namedHostname.isEmpty)
            #expect(testController.tailnetSettings.hasStoredSignIn == false)

            try assertLiveBootstrapUsesInjectedStores(
                liveDefaults: liveDefaults,
                failingBackend: failingBackend,
                seededCloudflareStore: seededCloudflareStore
            )
        }
    }

    @MainActor
    private func assertLiveBootstrapUsesInjectedStores(
        liveDefaults: UserDefaults,
        failingBackend: StubIdentityKeychainBackend,
        seededCloudflareStore: HostCloudflareConfigStore
    ) throws {
        let liveTailnetBackend = StubIdentityKeychainBackend()
        let livePeerStore = KeychainPeerStore(backend: StubIdentityKeychainBackend())
        let liveRevokeStore = HostRevokeMarks(backend: StubIdentityKeychainBackend())
        var liveCounts = StoreEvaluationCounts()
        let liveController = HostAppBootstrap.makeInitialController(
            environment: [:],
            liveDefaults: liveDefaults,
            identityStore: liveCounts.makeIdentity(backend: failingBackend),
            tailnetStateKeyStore: liveCounts.makeTailnet(backend: liveTailnetBackend),
            peerStore: liveCounts.recordPeers(livePeerStore),
            revokeMarkStore: liveCounts.recordRevokes(liveRevokeStore),
            cloudflareConfigStore: liveCounts.recordCloudflare(seededCloudflareStore),
            downloadsDirectory: .temporaryDirectory.appending(path: UUID().uuidString)
        )
        #expect(liveCounts == StoreEvaluationCounts(identity: 1, tailnet: 1, peers: 1, revokes: 1, cloudflare: 1))
        #expect(liveController.identityStore != nil)
        #expect(AskScreen.owner.mac === liveController)
        #expect(liveController.sharing.screenServices.check != nil)
        #expect(liveController.sharing.setup.services.place != .applications)
        #expect((liveController.peerStore as? KeychainPeerStore) === livePeerStore)
        #expect((liveController.revokeMarkStore as? HostRevokeMarks) === liveRevokeStore)
        #expect(liveController.hostPublicKey == nil)
        #expect(liveController.lastErrorMessage != nil)
        #expect(liveController.hostTailnet != nil)
        #expect(liveController.fieldLeave.appSwitch.openApps().contains { $0.bundleID == NextApp.finder })
        #expect(liveController.onlyThisDisplay == nil)
        #expect(!liveController.localProtocolFeatures.contains(.onlyThisDisplay))
        #expect(!liveController.offersBlackScreens)
        #expect(!liveController.localProtocolFeatures.contains(.blackScreens))
        #expect(
            try liveTailnetBackend.readData(
                service: HostTailnetStateKeyStore.defaultService,
                account: HostTailnetStateKeyStore.defaultAccount
            )?.count == HostTailnetStateKeyStore.keyByteCount
        )
        #expect(liveController.cloudflareConfigStore != nil)
        #expect(liveController.cloudflareState.namedHostname == "mac.example.com")
        #expect(liveController.cloudflareState.tunnelTokenDraft == sampleTunnelToken("stub"))
        #expect(liveController.tailnetSettings.hasStoredSignIn)

        liveDefaults.set(true, forKey: HostAppBootstrap.onlyThisDisplayKey)
        liveDefaults.set(true, forKey: HostAppBootstrap.blackScreensKey)
        let withTheKey = HostAppBootstrap.makeInitialController(
            environment: [:],
            liveDefaults: liveDefaults,
            identityStore: liveCounts.makeIdentity(backend: StubIdentityKeychainBackend()),
            tailnetStateKeyStore: liveCounts.makeTailnet(backend: liveTailnetBackend),
            peerStore: livePeerStore,
            revokeMarkStore: liveRevokeStore,
            cloudflareConfigStore: seededCloudflareStore,
            downloadsDirectory: .temporaryDirectory.appending(path: UUID().uuidString)
        )
        #expect(withTheKey.onlyThisDisplay != nil)
        #expect(withTheKey.localProtocolFeatures.contains(.onlyThisDisplay))
        #expect(HostKeyMark(defaults: liveDefaults).isSet)
        #expect(withTheKey.offersBlackScreens)
        #expect(withTheKey.localProtocolFeatures.contains(.blackScreens))
    }
}

private struct StoreEvaluationCounts: Equatable {
    var identity = 0
    var tailnet = 0
    var peers = 0
    var revokes = 0
    var cloudflare = 0

    mutating func makeIdentity(backend: any KeychainRecordBackend) -> HostIdentityStore {
        identity += 1
        return HostIdentityStore(backend: backend)
    }

    mutating func makeTailnet(backend: any KeychainRecordBackend) -> HostTailnetStateKeyStore {
        tailnet += 1
        return HostTailnetStateKeyStore(backend: backend)
    }

    mutating func makePeers(backend: any KeychainRecordBackend) -> KeychainPeerStore {
        peers += 1
        return KeychainPeerStore(backend: backend)
    }

    mutating func recordPeers(_ store: KeychainPeerStore) -> KeychainPeerStore {
        peers += 1
        return store
    }

    mutating func makeRevokes(backend: any KeychainRecordBackend) -> HostRevokeMarks {
        revokes += 1
        return HostRevokeMarks(backend: backend)
    }

    mutating func recordRevokes(_ store: HostRevokeMarks) -> HostRevokeMarks {
        revokes += 1
        return store
    }

    mutating func makeCloudflare(backend: any KeychainRecordBackend) -> HostCloudflareConfigStore {
        cloudflare += 1
        return HostCloudflareConfigStore(backend: backend)
    }

    mutating func recordCloudflare(_ store: HostCloudflareConfigStore) -> HostCloudflareConfigStore {
        cloudflare += 1
        return store
    }
}
