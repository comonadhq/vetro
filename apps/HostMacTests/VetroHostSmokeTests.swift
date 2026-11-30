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
        #expect(version == "0.1.0")
    }

    @Test("Test-host bootstrap skips system Keychain identity store")
    @MainActor
    func hostBootstrapSkipsSystemKeychainIdentityStore() {
        let failingBackend = StubIdentityKeychainBackend()
        failingBackend.setFailError(.peerPersistenceFailed("must not touch Keychain during tests"))

        let testController = HostAppBootstrap.makeInitialController(
            environment: ["XCTestConfigurationFilePath": "/tmp/test.xctestconfiguration"],
            identityStore: HostIdentityStore(backend: failingBackend)
        )
        #expect(testController.identityStore == nil)
        #expect(testController.hostPublicKey != nil)
        #expect(testController.lastErrorMessage == nil)

        let liveController = HostAppBootstrap.makeInitialController(
            environment: [:],
            identityStore: HostIdentityStore(backend: failingBackend)
        )
        #expect(liveController.identityStore != nil)
        #expect(liveController.hostPublicKey == nil)
        #expect(liveController.lastErrorMessage != nil)
    }
}
