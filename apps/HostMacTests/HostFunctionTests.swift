import Foundation
import Testing
@testable import VetroHost

@MainActor
@Suite("Each function has one place on the Mac app")
struct HostFunctionTests {
    @Test("A search finds each function, and the route opens its pane at its row [control:host-function-search]")
    func searchOpensThePaneAtTheRow() {
        for function in HostFunction.all {
            #expect(HostFunction.matching(function.title).first == function, "\(function.id)")
            let route = HostSettingsRoute(function)
            #expect(route.pane == function.pane)
            #expect(route.shown == function)
        }
        #expect(HostFunction.matching("view-only").map(\.id) == ["viewOnly"])
        #expect(HostFunction.matching("unlock").map(\.id) == ["unlockWithIPhone"])
        for (word, id) in [
            ("Gestures", "gestureShortcuts"), ("Cloudflare Access", "cloudflareTunnel"),
            ("Tailnet", "tailscaleAccount")
        ] {
            #expect(HostFunction.matching(word).map(\.id) == [id])
        }
        #expect(HostFunction.matching("Face ID").map(\.id) == [
            "phoneApproval",
            "unlockWithIPhone"
        ])
        #expect(HostFunction.matching("watch").isEmpty)
        #expect(HostFunction.matching("  ").isEmpty)
    }

    @Test("Pair Device opens over Devices from each link [control:host-pair-route]")
    func pairDeviceOpensOverDevices() {
        #expect(HostSettingsRoute.pairDevice.pane == .devices)
        #expect(HostSettingsRoute.pairDevice.isPairDevicePresented)
        #expect(!HostSettingsRoute(.pairDevice).isPairDevicePresented)
    }
}
