import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Testing
@testable import VetroHost

@Suite("Host pairing approvals")
@MainActor
struct HostPairingApprovalTests {
    enum Surface: String, CaseIterable, Sendable {
        case pairDeviceSheet
        case menuBar

        @MainActor
        func text(of host: HostSessionController) throws -> String {
            switch self {
            case .pairDeviceSheet:
                try visibleText(of: PairDeviceSheet(controller: host))
            case .menuBar:
                try visibleText(of: HostMenuBarView(
                    controller: host,
                    version: "v1.0.0 (42)",
                    settingsRoute: .constant(.remoteAccess)
                ))
            }
        }
    }

    @Test("Each pairing surface shows a pending Quick Tunnel approval with Deny", arguments: Surface.allCases)
    func surfaceShowsQuickTunnelApproval(surface: Surface) throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        host.cloudflareState.pendingQuickTunnelApproval = PendingQuickTunnelApprovalPrompt(
            attemptID: UUID(),
            clientName: "Field Tablet",
            shortAuthenticationString: "731905"
        )

        let text = try surface.text(of: host)

        #expect(text.contains("Approve Quick Tunnel pairing for Field Tablet?"))
        #expect(text.contains("Deny"))
    }

    @Test("Each pairing surface shows a pending manual code with Deny", arguments: Surface.allCases)
    func surfaceShowsPendingManualCode(surface: Surface) throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        host.activePairingOffer = try PairDeviceFixture.manualDetails.makeOffer(mode: .manualDetails)

        let text = try surface.text(of: host)

        #expect(text.contains("Match code 482913?"))
        #expect(text.contains("Deny"))
    }

    @Test("The Quick Tunnel approval names its code Session Code, as the rest of the Host does")
    func quickTunnelApprovalNamesTheSessionCode() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        host.cloudflareState.pendingQuickTunnelApproval = PendingQuickTunnelApprovalPrompt(
            attemptID: UUID(),
            clientName: "Field Tablet",
            shortAuthenticationString: "731905"
        )

        let text = try Surface.pairDeviceSheet.text(of: host)

        #expect(text.contains("Session Code: 731905"))
        #expect(!text.contains("SAS"))
    }

    @Test("A click on an old manual code row leaves the newer code pending")
    func oldManualCodeRowLeavesTheNewerCodePending() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        let port = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let clientKey = NoisePrivateKey()
        let oldClient = ClientQuicTransport(clientStaticKey: clientKey)
        let newClient = ClientQuicTransport(clientStaticKey: clientKey)
        let oldOffer = try await controller.beginPairing(mode: .manualDetails)
        let oldAttempt = Task {
            try await oldClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: oldOffer.ticket.preSharedKey
            )
        }
        try await waitUntilMain { !controller.pendingPairingApprovals.isEmpty }
        let oldRow = try #require(controller.pendingPairingApprovals.first)
        let newOffer = try await controller.beginPairing(mode: .manualDetails)
        _ = await oldAttempt.result
        let newAttempt = Task {
            try await newClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: newOffer.ticket.preSharedKey
            )
        }
        try await waitUntilMain { controller.pendingPairingApprovals.contains { $0 != oldRow } }
        let newRow = try #require(controller.pendingPairingApprovals.first)

        controller.resolve(oldRow, approved: true)

        #expect(controller.pendingPairingApprovals == [newRow])
        controller.resolve(newRow, approved: false)
        _ = await newAttempt.result
        await oldClient.close()
        await newClient.close()
        await controller.stopHosting()
    }

    @Test("A click on an old Quick Tunnel row leaves the newer pairing pending")
    func oldQuickTunnelRowLeavesTheNewerPairingPending() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://amber-fox-42.trycloudflare.com"])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)
        _ = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        let loopbackPort = try #require(controller.cloudflareState.loopbackPort)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: loopbackPort, isQuickTunnel: true)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let clientKey = NoisePrivateKey()
        let oldClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        let newClient = ClientDualWebSocketTransport(clientStaticKey: clientKey)
        let oldOffer = try await controller.beginPairing(mode: .qrCode)
        let oldAttempt = Task {
            try await oldClient.pair(
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                ticketID: oldOffer.ticket.ticketID,
                preSharedKey: oldOffer.ticket.preSharedKey
            )
        }
        try await waitUntilMain { !controller.pendingPairingApprovals.isEmpty }
        let oldRow = try #require(controller.pendingPairingApprovals.first)
        let newOffer = try await controller.beginPairing(mode: .qrCode)
        _ = await oldAttempt.result
        let newAttempt = Task {
            try await newClient.pair(
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                ticketID: newOffer.ticket.ticketID,
                preSharedKey: newOffer.ticket.preSharedKey
            )
        }
        try await waitUntilMain { controller.pendingPairingApprovals.contains { $0 != oldRow } }
        let newRow = try #require(controller.pendingPairingApprovals.first)

        controller.resolve(oldRow, approved: true)

        #expect(controller.pendingPairingApprovals == [newRow])
        controller.resolve(newRow, approved: false)
        _ = await newAttempt.result
        await oldClient.close()
        await newClient.close()
        await controller.stopHosting()
    }
}
