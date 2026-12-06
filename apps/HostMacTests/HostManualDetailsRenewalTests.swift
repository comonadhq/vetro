import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
@testable import VetroHost

@Suite("Manual Details key renewal")
@MainActor
struct HostManualDetailsRenewalTests {
    @Test("Manual Details shows a fresh key after the Host denies its code")
    func manualDetailsRenewsAfterADeny() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let denied = try await controller.beginPairing(mode: .manualDetails)
        let client = ClientQuicTransport()
        let attempt = Task {
            try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: denied.ticket.preSharedKey,
                clientName: "Denied iPad"
            )
        }
        try await waitUntilMain { controller.activePairingOffer?.pendingManualCode != nil }

        let deniedAttempt = try #require(controller.activePairingOffer?.pendingManualCode?.attemptID)
        controller.denyManualSAS(attemptID: deniedAttempt)
        let renewal = Task { try await controller.keepPairingOfferFresh() }
        try await waitUntilMain { controller.activePairingOffer?.ticket.ticketID != denied.ticket.ticketID }
        renewal.cancel()
        try await renewal.value

        #expect(controller.activePairingOffer?.mode == .manualDetails)
        #expect(controller.activePairingOffer?.manualPreSharedKey != denied.manualPreSharedKey)
        _ = await attempt.result
        await client.close()
        await controller.stopHosting()
    }

    @Test("Manual Details shows a fresh key after the Host denies the Quick Tunnel pairing of an approved code")
    func manualDetailsRenewsAfterAQuickTunnelDeny() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://amber-fox-42.trycloudflare.com"])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)
        _ = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        let loopbackPort = try #require(controller.cloudflareState.loopbackPort)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: loopbackPort, isQuickTunnel: true)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let used = try await controller.beginPairing(mode: .manualDetails)
        let client = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        let attempt = Task {
            try await client.pair(
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                ticketID: used.ticket.ticketID,
                preSharedKey: used.ticket.preSharedKey,
                clientName: "Quick Phone"
            )
        }
        try await waitUntilMain { controller.activePairingOffer?.pendingManualCode != nil }
        let codeRow = try #require(controller.pendingPairingApprovals.first)
        controller.resolve(codeRow, approved: true)
        try await waitUntilMain { controller.cloudflareState.pendingQuickTunnelApproval != nil }
        let quickTunnelRow = try #require(controller.pendingPairingApprovals.first)

        controller.resolve(quickTunnelRow, approved: false)
        let renewal = Task { try await controller.keepPairingOfferFresh() }
        try await waitUntilMain { controller.activePairingOffer?.ticket.ticketID != used.ticket.ticketID }
        renewal.cancel()
        try await renewal.value

        #expect(controller.activePairingOffer?.mode == .manualDetails)
        #expect(controller.activePairingOffer?.manualPreSharedKey != used.manualPreSharedKey)
        _ = await attempt.result
        await client.close()
        await controller.stopHosting()
    }

    @Test("Manual Details shows a fresh key when its ticket expires")
    func manualDetailsRenewsWhenItsTicketExpires() async throws {
        let now = Mutex<Int64>(1_800_000_000)
        let controller = makeRemoteSetupHost(hostTailnet: nil, clock: { now.withLock { $0 } })
        try await controller.startHosting(port: 0)
        let expired = try await controller.beginPairing(mode: .manualDetails)
        now.withLock { $0 += PairingTicket.defaultTTLSeconds }

        let renewal = Task { try await controller.keepPairingOfferFresh() }
        try await waitUntilMain { controller.activePairingOffer?.ticket.ticketID != expired.ticket.ticketID }
        renewal.cancel()
        try await renewal.value

        #expect(controller.activePairingOffer?.mode == .manualDetails)
        #expect(controller.activePairingOffer?.manualPreSharedKey != expired.manualPreSharedKey)
        await controller.stopHosting()
    }
}
