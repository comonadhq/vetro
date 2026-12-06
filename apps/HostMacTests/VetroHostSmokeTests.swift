import CoreProtocol
import Foundation
import Testing
@testable import VetroHost

struct VetroHostSmokeTests {
    @Test
    func hostEntitlementMatchesBuildConfiguration() {
        #if VETRO_DISABLE_BILLING
            #expect(HostRuntimeInfo.entitlementMode == .selfBuilt)
            #expect(HostRuntimeInfo.statusSummary == "Self-built host ready")
        #else
            #expect(HostRuntimeInfo.entitlementMode == .storeKitManaged)
            #expect(HostRuntimeInfo.statusSummary == "Host ready")
        #endif
    }

    @Test
    func hostInfoPlistDeclaresBonjourService() {
        let services = Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String]
        #expect(services == ["_vetro._udp"])
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #expect(version == "0.2.0")
    }

    @Test("VetroHost bundle includes macOS release icon and menu-bar metadata [control:host-release-metadata]")
    func hostBundleMeetsReleaseMetadataRequirements() throws {
        let infoURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Info.plist")
        let rawData = try Data(contentsOf: infoURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: rawData, format: nil) as? [String: Any]
        )

        #expect(plist["CFBundleIdentifier"] as? String == "uk.co.comonad.vetro.host")
        #expect(plist["CFBundleDisplayName"] as? String == "Vetro Host")
        #expect(plist["CFBundleShortVersionString"] as? String == "0.2.0")
        #expect(plist["CFBundleIconName"] as? String == "AppIcon")
        #expect(plist["LSUIElement"] as? Bool == true)
        #expect(plist["LSApplicationCategoryType"] as? String == "public.app-category.utilities")
        #expect(plist["NSBonjourServices"] as? [String] == ["_vetro._udp"])
        #expect((plist["NSLocalNetworkUsageDescription"] as? String)?.isEmpty == false)
        #expect(plist["SUEnableAutomaticChecks"] as? Bool == true)
        let feedURL = (plist["SUFeedURL"] as? String) ?? ""
        let publicKey = (plist["SUPublicEDKey"] as? String) ?? ""
        #if VETRO_DISABLE_BILLING
            #expect(feedURL.isEmpty)
            #expect(publicKey.isEmpty)
        #else
            #expect(feedURL == "https://github.com/comonadhq/vetro/releases/download/appcast/appcast.xml")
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
        let liveDomain = "uk.co.comonad.vetro.host.test-host.\(UUID().uuidString)"
        let liveDefaults = try #require(UserDefaults(suiteName: liveDomain))
        defer { liveDefaults.removePersistentDomain(forName: liveDomain) }
        HostTailnetSettings(defaults: liveDefaults).setHasStoredSignIn(true)

        let testController = HostAppBootstrap.makeInitialController(
            environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
            liveDefaults: liveDefaults,
            identityStore: HostIdentityStore(backend: failingBackend),
            tailnetStateKeyStore: HostTailnetStateKeyStore(backend: failingBackend)
        )
        #expect(testController.identityStore == nil)
        #expect(testController.hostPublicKey != nil)
        #expect(testController.lastErrorMessage == nil)
        #expect(testController.hostTailnet == nil)
        #expect(testController.tailnetSettings.hasStoredSignIn == false)

        let liveController = HostAppBootstrap.makeInitialController(
            environment: [:],
            liveDefaults: liveDefaults,
            identityStore: HostIdentityStore(backend: failingBackend),
            tailnetStateKeyStore: HostTailnetStateKeyStore(backend: StubIdentityKeychainBackend())
        )
        #expect(liveController.identityStore != nil)
        #expect(liveController.hostPublicKey == nil)
        #expect(liveController.lastErrorMessage != nil)
        #expect(liveController.hostTailnet != nil)
        #expect(liveController.tailnetSettings.hasStoredSignIn)
    }
}
