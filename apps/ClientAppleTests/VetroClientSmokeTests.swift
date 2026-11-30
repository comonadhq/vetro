import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

struct VetroClientSmokeTests {
    @Test
    func clientEntitlementMatchesBuildConfiguration() {
        #if VETRO_DISABLE_BILLING
            #expect(ClientRuntimeInfo.entitlementMode == .selfBuilt)
            #expect(ClientRuntimeInfo.statusSummary == "Self-built client ready")
        #else
            #expect(ClientRuntimeInfo.entitlementMode == .storeKitManaged)
            #expect(ClientRuntimeInfo.statusSummary == "Client ready")
        #endif
    }

    @Test
    func clientInfoPlistDeclaresBonjourService() {
        let services = Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String]
        #expect(services == ["_vetro._udp"])
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #expect(version == "0.1.0")
    }
}
