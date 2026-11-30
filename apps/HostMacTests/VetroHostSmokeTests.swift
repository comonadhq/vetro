import CoreProtocol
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
}
