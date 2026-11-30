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
}
