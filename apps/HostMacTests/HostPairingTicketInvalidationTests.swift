import AppKit
import CryptoNoise
import Foundation
import NetworkAdapters
import SwiftUI
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

private final class PairingInvalidationHoldGate: Sendable {
    private struct State {
        var released = false
        var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    }

    private let state = Mutex(State())

    func wait() async {
        let waiterID = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow = state.withLock { box -> Bool in
                    if box.released || Task.isCancelled { return true }
                    box.waiters[waiterID] = continuation
                    return false
                }
                if resumeNow {
                    continuation.resume()
                }
            }
        } onCancel: {
            let continuation = state.withLock { box in
                box.waiters.removeValue(forKey: waiterID)
            }
            continuation?.resume()
        }
    }

    func release() {
        let pending = state.withLock { box -> [CheckedContinuation<Void, Never>] in
            box.released = true
            let waiters = Array(box.waiters.values)
            box.waiters.removeAll()
            return waiters
        }
        for waiter in pending {
            waiter.resume()
        }
    }
}

@Suite("Host pairing ticket invalidation")
@MainActor
struct HostPairingTicketInvalidationTests {
    @Test(
        "Closing Pair Device invalidates its active QR ticket [control:host-pair-sheet-dismiss-invalidates]"
    )
    func closingPairDeviceInvalidatesActiveQRTicket() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let port = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)

        let sheet = NSHostingView(rootView: PairDeviceSheet(controller: controller))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        window.orderFront(nil)

        try await waitUntilMain { controller.activePairingOffer?.mode == .qrCode }
        let shownOffer = try #require(controller.activePairingOffer)

        let holdGate = PairingInvalidationHoldGate()
        defer { holdGate.release() }
        controller.pendingPairingInvalidationTask = Task { await holdGate.wait() }

        window.contentView = nil
        window.orderOut(nil)
        try await waitUntilMain { controller.activePairingOffer == nil }
        #expect(controller.pendingPairingInvalidationTask != nil)

        let client = ClientQuicTransport()
        defer { Task { await client.close() } }
        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: shownOffer.ticket.preSharedKey,
                clientName: "Post-Dismiss Client"
            )
        }
        await #expect(throws: NetworkAdapterError.pairingNotActive) {
            _ = try await controller.pairingRegistry.consume(
                ticketID: shownOffer.ticket.ticketID,
                nowUnixSeconds: shownOffer.ticket.expiresAtUnixSeconds - 1
            )
        }
        #expect(controller.pairedPeers.isEmpty)
        holdGate.release()
        await controller.pendingPairingInvalidationTask?.value
    }

    @Test(
        "Stopping hosting invalidates earlier QR tickets across restart [control:host-stop-hosting-invalidates-qr]"
    )
    func stoppingHostingInvalidatesEarlierQRTicket() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let hostPublicKey = try #require(controller.hostPublicKey)

        let qrOffer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let manualOffer = try await controller.beginPairing(mode: .manualDetails, advertisedHost: "127.0.0.1")
        let port = try #require(controller.listeningPort)

        let staleQRClient = ClientQuicTransport()
        defer { Task { await staleQRClient.close() } }
        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await staleQRClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: qrOffer.ticket.preSharedKey,
                clientName: "Switched-To-Manual Client"
            )
        }
        #expect(manualOffer.mode == .manualDetails)

        let preStopOffer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        await controller.stopHosting()
        try await controller.startHosting(port: 0)
        let restartedPort = try #require(controller.listeningPort)

        let postStopClient = ClientQuicTransport()
        defer { Task { await postStopClient.close() } }
        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await postStopClient.pair(
                host: "127.0.0.1",
                port: restartedPort,
                hostPublicKey: hostPublicKey,
                preSharedKey: preStopOffer.ticket.preSharedKey,
                clientName: "Restarted-Host Client"
            )
        }
        #expect(controller.pairedPeers.isEmpty)
    }

    @Test("Dismissing Pair Device immediately before reopening drains invalidation before the new ticket issues")
    func dismissThenImmediateBeginPairingKeepsNewTicketActive() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let port = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)

        let dismissedOffer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        controller.dismissPairingOffer()
        let freshOffer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")

        let staleClient = ClientQuicTransport()
        defer { Task { await staleClient.close() } }
        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await staleClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: dismissedOffer.ticket.preSharedKey,
                clientName: "Old Offer Client"
            )
        }

        let freshClient = ClientQuicTransport()
        defer { Task { await freshClient.close() } }
        let sas = try await freshClient.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostPublicKey,
            preSharedKey: freshOffer.ticket.preSharedKey,
            clientName: "Fresh Offer Client"
        )
        #expect(sas.count == 6)
    }

    @Test("Dismissing Pair Device denies an active Quick Tunnel approval prompt and invalidates its offer")
    func dismissPairingOfferDeniesActiveQuickTunnelApproval() async throws {
        let runner = StubHostCloudflaredRunner(stderrLines: ["INF https://amber-fox-42.trycloudflare.com"])
        let controller = try makeHostCFController(runner: runner)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        _ = try await controller.setQuickTunnelEnabled(true, loopbackPort: 0)
        let loopbackPort = try #require(controller.cloudflareState.loopbackPort)
        let endpoint = try DualWebSocketEndpoint(loopbackPort: loopbackPort, isQuickTunnel: true)
        let hostPublicKey = try #require(controller.hostPublicKey)

        let offer = try await controller.beginPairing(mode: .qrCode)
        let client = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        defer { Task { await client.close() } }
        let pairTask = Task {
            try await client.pair(
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                ticketID: offer.ticket.ticketID,
                preSharedKey: offer.ticket.preSharedKey,
                clientName: "Quick Dismiss Client"
            )
        }
        try await waitUntilQuickApprovalVisible(on: controller)
        let attemptID = try #require(controller.cloudflareState.pendingQuickTunnelApproval?.attemptID)

        let holdGate = PairingInvalidationHoldGate()
        defer { holdGate.release() }
        controller.pendingPairingInvalidationTask = Task { await holdGate.wait() }

        controller.dismissPairingOffer()
        #expect(controller.pendingPairingInvalidationTask != nil)
        controller.approveQuickTunnelPairing(attemptID: attemptID)

        await #expect(throws: NetworkAdapterError.quickTunnelApprovalDenied) {
            _ = try await pairTask.value
        }
        #expect(controller.cloudflareState.pendingQuickTunnelApproval == nil)
        #expect(controller.pairedPeers.isEmpty)
        holdGate.release()
        await controller.pendingPairingInvalidationTask?.value
    }

    @Test("Switching to Manual Details revokes the previous QR ticket before delayed route lookup finishes")
    func switchingToManualDetailsRevokesQRTicketBeforeDelayedRouteLookup() async throws {
        let driver = HostFakeTailnetDriver(status: .success(signedOutTailnetStatus))
        let controller = makeRemoteSetupHost(hostTailnet: makeFakeHostTailnet(driver: driver))
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let port = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)

        let qrOffer = try await controller.beginPairing(mode: .qrCode, advertisedHost: "127.0.0.1")
        let routeGate = HostTestPauseGate()
        defer { Task { await routeGate.release() } }
        await driver.pauseNextStatusRead(on: routeGate)

        let switchTask = Task { try await controller.beginPairing(mode: .manualDetails) }
        await withTaskCancellationHandler {
            await routeGate.waitUntilPaused()
        } onCancel: {
            Task { await routeGate.release() }
        }

        #expect(controller.activePairingOffer == nil)
        let client = ClientQuicTransport()
        defer { Task { await client.close() } }
        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: qrOffer.ticket.preSharedKey,
                clientName: "Delayed Switch Client"
            )
        }
        await #expect(throws: NetworkAdapterError.pairingNotActive) {
            _ = try await controller.pairingRegistry.consume(
                ticketID: qrOffer.ticket.ticketID,
                nowUnixSeconds: qrOffer.ticket.expiresAtUnixSeconds - 1
            )
        }

        await routeGate.release()
        let manualOffer = try await switchTask.value
        #expect(manualOffer.mode == .manualDetails)
        #expect(controller.activePairingOffer?.ticket.offerID == manualOffer.ticket.offerID)
        #expect(controller.pairedPeers.isEmpty)
    }

    @Test("Switching to Manual Details revokes the previous QR ticket even when route lookup fails")
    func failedManualDetailsRouteLookupStillRevokesPreviousQRTicket() async throws {
        let lanHost = Mutex<String?>("192.168.1.42")
        let controller = try HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            hostName: "Studio Mac",
            enableBonjour: false,
            peerStore: InMemoryPeerStore(),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            lanAddressResolver: { lanHost.withLock { $0 } },
            hostTailnet: nil,
            tailnetSettings: makeIsolatedHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let port = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)

        let qrOffer = try await controller.beginPairing(mode: .qrCode)
        lanHost.withLock { $0 = nil }

        await #expect(throws: TransportError.noAvailableRoutes) {
            _ = try await controller.beginPairing(mode: .manualDetails)
        }
        #expect(controller.activePairingOffer == nil)

        let client = ClientQuicTransport()
        defer { Task { await client.close() } }
        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: qrOffer.ticket.preSharedKey,
                clientName: "Failed Switch Client"
            )
        }
        await #expect(throws: NetworkAdapterError.pairingNotActive) {
            _ = try await controller.pairingRegistry.consume(
                ticketID: qrOffer.ticket.ticketID,
                nowUnixSeconds: qrOffer.ticket.expiresAtUnixSeconds - 1
            )
        }
        #expect(controller.pairedPeers.isEmpty)
    }

    @Test("Pair Device renews its visible QR code immediately after a Client pairs")
    func pairDeviceSheetRenewsVisibleOfferAfterSuccessfulPairing() async throws {
        let controller = makeRemoteSetupHost(hostTailnet: nil)
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }
        let port = try #require(controller.listeningPort)
        let hostPublicKey = try #require(controller.hostPublicKey)

        let sheet = NSHostingView(rootView: PairDeviceSheet(controller: controller))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = sheet
        window.orderFront(nil)
        defer {
            window.contentView = nil
            window.orderOut(nil)
        }

        try await waitUntilMain { controller.activePairingOffer?.mode == .qrCode }
        let firstOffer = try #require(controller.activePairingOffer)

        let client = ClientQuicTransport()
        defer { Task { await client.close() } }
        let sas = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostPublicKey,
            preSharedKey: firstOffer.ticket.preSharedKey,
            clientName: "Paired iPad"
        )
        #expect(sas.count == 6)

        try await waitUntilMain { hasReplacedPairingOffer(firstOffer, on: controller) }
        let renewedOffer = try #require(controller.activePairingOffer)
        #expect(renewedOffer.mode == .qrCode)
        #expect(renewedOffer.ticket.offerID != firstOffer.ticket.offerID)
        let text = try await waitForVisibleText("Show Manual Details", in: sheet)
        #expect(text.contains("Show Manual Details"))
        #expect(text.contains(renewedOffer.manualHostAddress))
    }
}
