import NetworkAdapters
import Testing
import TransportCore
@testable import VetroHost

@MainActor
@Suite("A tunnel that the Mac cannot restore keeps the sharing", .serialized)
struct HostTemporaryTunnelTests {
    @Test("With 0 paired phones, Pair Device keeps the Quick Tunnel of a closed pane [control:host-share-quick-tunnel]")
    func quickTunnelStaysForPairDevice() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://amber-fox-42.trycloudflare.com"])
        let controller = try makeHostCFController(runner: runner, peerStore: InMemoryPeerStore())
        controller.sharing.wish = .on
        await controller.startManagingSharing(networkPaths: NoNetworkUpdates())
        await controller.remoteSetupDidOpen()
        _ = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)

        await controller.remoteSetupDidClose()
        await controller.beginSharingSetupWork(.pairing)
        let offer = try await controller.beginPairing(mode: .qrCode)
        #expect(offer.advertisedRoutes.contains(.cloudflareQuickTunnel(hostname: "amber-fox-42.trycloudflare.com")))
        await controller.pairDeviceDidClose()
        #expect(controller.isHosting)

        _ = try await controller.setQuickTunnelEnabled(false)
        #expect(!controller.isHosting)
        #expect(!controller.cloudflareState.hasTemporaryTunnel)
        controller.stopManagingSharing()
    }
}
