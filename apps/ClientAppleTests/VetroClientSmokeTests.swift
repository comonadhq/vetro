import CoreProtocol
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
}
