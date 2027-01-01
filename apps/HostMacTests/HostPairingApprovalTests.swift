import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

@Suite("Host pairing approvals")
@MainActor
struct HostPairingApprovalTests {
    enum Surface: String, CaseIterable, Sendable {
        case pairDeviceSheet
        case menuBar

        @MainActor
        func text(of host: HostSessionController, expecting expected: [String]) throws -> VisibleText {
            switch self {
            case .pairDeviceSheet:
                try visibleText(of: PairDeviceSheet(controller: host), expecting: expected)
            case .menuBar:
                try visibleText(
                    of: HostMenuBarView(
                        controller: host,
                        lifecycleStore: makeTestLifecycleStore(),
                        settingsRoute: .constant(.remoteAccess)
                    ),
                    expecting: expected
                )
            }
        }
    }

    @Test(
        "Each surface shows each pending approval, and the sheet hides the used code [control:host-pair-hides-used]",
        arguments: Surface.allCases
    )
    func surfaceShowsPendingApprovals(surface: Surface) throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        host.sharing.devices = .loaded(count: 0)
        host.cloudflareState.pendingQuickTunnelApproval = PendingQuickTunnelApprovalPrompt(
            attemptID: UUID(),
            clientName: "Field Tablet",
            shortAuthenticationString: "731905"
        )
        host.activePairingOffer = try PairDeviceFixture.approval.makeOffer(mode: .manualDetails)
        let approvals = ["Pair Field Tablet through Quick Tunnel?", "Does your phone show 482913?", "Yes, Pair It"]
        let ofTheSheet = ["Approve only if your device shows 731905.", "Your phone waits for your answer."]

        let text = try surface.text(of: host, expecting: surface == .menuBar ? approvals : approvals + ofTheSheet)

        for approval in approvals {
            #expect(text.contains(approval))
        }
        if surface == .pairDeviceSheet {
            #expect(ofTheSheet.allSatisfy { text.contains($0) }, "\(text)")
            #expect(!text.description.contains(/\bSAS\b/))
            #expect(text.lacks("Pairing Link"))
            #expect(text.lacks("Type It Instead"))
            #expect(text.lacks("Back to the Code"))
        }
    }

    @Test("Before a device uses the code, the sheet offers the link and each value")
    func unusedCodeOffersTheLink() throws {
        let host = makeRemoteSetupHost(hostTailnet: nil)
        host.isHosting = true
        host.listeningPort = 47800
        host.sharing.devices = .loaded(count: 0)
        host.activePairingOffer = try PairDeviceFixture.manualDetails.makeOffer(mode: .manualDetails)
        let words = ["Copy Pairing Link", "Type It Instead"]
        let text = try visibleText(of: PairDeviceSheet(controller: host), expecting: words)
        #expect(words.allSatisfy { text.contains($0) }, "\(text)")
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

        #expect(controller.approvePairing(oldRow, by: DesktopHand(.hardware)))

        #expect(controller.pendingPairingApprovals == [newRow])
        controller.denyPairing(newRow)
        _ = await newAttempt.result
        await oldClient.close()
        await newClient.close()
        await controller.stopHosting()
    }

    @Test(
        "The idle limit of the tunnel does not end an open question [control:host-pair-tunnel-in-use]",
        arguments: [PairingChannelMode.qrCode, .manualDetails]
    )
    func idleLimitDoesNotEndAnOpenQuestion(mode: PairingChannelMode) async throws {
        let now = Mutex<Int64>(1_800_000_000)
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://quiet-fox.trycloudflare.com"])
        let controller = try makeHostCFController(runner: runner, clock: { now.withLock { $0 } })
        controller.cloudflareState.quickTunnelGuard = QuickTunnelGuard(
            isEnabled: false,
            requiresHostApproval: true,
            maxIdleSeconds: 60
        )
        try await controller.startHosting(port: 0)
        _ = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        let loopbackPort = try #require(controller.cloudflareState.loopbackPort)
        let hostPublicKey = try #require(controller.hostPublicKey)
        let offer = try await controller.beginPairing(mode: mode)
        let client = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        let attempt = Task {
            try await client.pair(
                endpoint: DualWebSocketEndpoint(loopbackPort: loopbackPort, isQuickTunnel: true),
                hostPublicKey: hostPublicKey,
                ticketID: offer.ticket.ticketID,
                preSharedKey: offer.ticket.preSharedKey
            )
        }
        try await waitUntilMain { !controller.pendingPairingApprovals.isEmpty }
        let question = try #require(controller.pendingPairingApprovals.first)

        now.withLock { $0 += 90 }
        try await waitUntilMain {
            await controller.cloudflaredSupervisor?.quickTunnelExpiresAtUnixSeconds != 1_800_000_060
        }

        #expect(await controller.cloudflaredSupervisor?.quickTunnelExpiresAtUnixSeconds == 1_800_000_150)
        #expect(controller.pendingPairingApprovals == [question])
        controller.denyPairing(question)
        _ = await attempt.result
        await client.close()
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

        #expect(controller.approvePairing(oldRow, by: DesktopHand(.hardware)))

        #expect(controller.pendingPairingApprovals == [newRow])
        controller.denyPairing(newRow)
        _ = await newAttempt.result
        await oldClient.close()
        await newClient.close()
        await controller.stopHosting()
    }
}
