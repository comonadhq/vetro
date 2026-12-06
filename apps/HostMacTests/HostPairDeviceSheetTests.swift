import Testing
@testable import VetroHost

@Suite("Host Pair Device sheet")
@MainActor
struct HostPairDeviceSheetTests {
    @Test("Manual Details names its keys as the Client manual form does")
    func manualDetailsUseTheClientFieldNames() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        host.activePairingOffer = try PairDeviceFixture.manualDetails.makeOffer(mode: .manualDetails)

        let text = try visibleText(of: PairDeviceSheet(controller: host))

        #expect(text.localizedCaseInsensitiveContains("Host Key"))
        #expect(text.localizedCaseInsensitiveContains("Pre-Shared Key"))
    }
}
