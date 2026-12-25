import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

private actor PairingApprovalGate {
    private var enteredCount = 0
    private var shouldHold = false
    private var decision: Bool?
    private var decisionWaiters: [CheckedContinuation<Bool, Never>] = []

    func armHold() {
        shouldHold = true
        decision = nil
    }

    func resetAllowImmediately() {
        shouldHold = false
        decision = nil
    }

    func waitForDecision() async -> Bool {
        enteredCount += 1
        guard shouldHold else {
            return true
        }
        if let decision {
            return decision
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if let decision {
                    continuation.resume(returning: decision)
                } else if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    decisionWaiters.append(continuation)
                }
            }
        } onCancel: {
            Task { await self.resume(false) }
        }
    }

    func count() -> Int {
        enteredCount
    }

    func waitForCount(_ target: Int, timeoutSeconds: TimeInterval = 2.0) async -> Bool {
        let deadline = deadlineFromNow(seconds: timeoutSeconds)
        while enteredCount < target, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return enteredCount >= target
    }

    func resume(_ approved: Bool) {
        if decision == nil {
            decision = approved
        }
        let waiters = decisionWaiters
        decisionWaiters.removeAll()
        for waiter in waiters {
            waiter.resume(returning: decision ?? approved)
        }
    }
}

@Suite("Pairing Ticket Invalidation", .loopbackNetwork, .timeLimit(.minutes(1)))
struct PairingTicketInvalidationTests {
    @Test(
        "Superseding, dismissing, or stopping invalidates earlier QR tickets [control:pairing-supersede-invalidation]"
    )
    func supersedingDismissingOrStoppingInvalidatesEarlierQRTickets() async throws {
        try await assertRegistryIgnoresStaleOwnerGenerations()

        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let sharedRegistry = PairingRegistry()
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            pairingRegistry: sharedRegistry
        )
        let server = HostQuicServer(arbiter: arbiter)
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let oldQR = await server.beginPairing(mode: .qrCode)
        _ = await server.beginPairing(mode: .manualDetails)
        try await assertQuicPairFailsExpired(
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: oldQR.preSharedKey,
            clientName: "Stale QR Client"
        )

        let dismissedQR = await server.beginPairing(mode: .qrCode)
        await server.endPairing()
        try await assertQuicPairFailsExpired(
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: dismissedQR.preSharedKey,
            clientName: "Dismissed QR Client"
        )

        let preStopQR = await server.beginPairing(mode: .qrCode)
        await arbiter.stopAll()
        await server.stop()
        let restartedPort = try await server.listen(port: 0)
        try await assertQuicPairFailsExpired(
            port: restartedPort,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: preStopQR.preSharedKey,
            clientName: "Post-Stop QR Client"
        )
        #expect(try await peerStore.loadPeers().isEmpty)
    }

    @Test(
        "Manual Details and Quick Tunnel approvals reject superseded offers [control:pairing-approval-supersede-fence]"
    )
    func approvalPathsRejectSupersededOffers() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let quickGate = PairingApprovalGate()
        let manualGate = PairingApprovalGate()
        let fixedClock: @Sendable () -> Int64 = { 1_800_000_000 }
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            clock: fixedClock,
            manualSASVerifier: { _ in
                await manualGate.waitForDecision()
            },
            quickTunnelApprovalVerifier: { _ in
                await quickGate.waitForDecision()
            }
        )
        let quickGuard = QuickTunnelGuard(isEnabled: true, requiresHostApproval: true, maxIdleSeconds: 120)
        let wssServer = HostDualWebSocketServer(
            arbiter: arbiter,
            routeMode: .quickTunnel(guard: quickGuard, startedAtUnixSeconds: 1_800_000_000),
            clock: fixedClock
        )
        let wssPort = try await wssServer.listen(port: 0)
        defer { Task { await wssServer.stop() } }
        let endpoint = try DualWebSocketEndpoint(loopbackPort: wssPort, isQuickTunnel: true)

        try await assertQuickTunnelSupersededBeforeConsumeRejected(
            arbiter: arbiter,
            endpoint: endpoint,
            hostPublicKey: hostKey.publicKey,
            quickGate: quickGate
        )
        try await assertQuickTunnelInFlightRejectedOnSupersedeAndDismiss(
            arbiter: arbiter,
            endpoint: endpoint,
            hostPublicKey: hostKey.publicKey,
            quickGate: quickGate
        )
        try await assertManualDetailsOverQuickTunnelChecksOfferLifecycle(
            arbiter: arbiter,
            endpoint: endpoint,
            hostPublicKey: hostKey.publicKey,
            gates: (manual: manualGate, quick: quickGate),
            peerStore: peerStore
        )
    }

    @Test("The Host reports the use of a code and a failure, and a replay reports nothing [control:pairing-events]")
    func hostReportsTheUseOfACode() async throws {
        let hostKey = NoisePrivateKey()
        let server = HostQuicServer(hostStaticKey: hostKey, peerStore: InMemoryPeerStore())
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }
        let events = Mutex<[String]>([])
        await server.setSessionEventHandler { event in
            switch event {
            case .connected: events.withLock { $0.append("connected") }
            case let .pairingStarted(offerID): events.withLock { $0.append("started \(offerID)") }
            case let .pairingFailed(offerID): events.withLock { $0.append("failed \(offerID)") }
            case .phoneWentSilent, .disconnected: break
            }
        }
        let (owner, guest, late) = (ClientQuicTransport(), ClientQuicTransport(), ClientQuicTransport())
        defer { Task { for client in [owner, guest, late] { await client.close() } } }
        let first = await server.beginPairing(mode: .qrCode)
        _ = try await owner.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: first.preSharedKey,
            clientName: "Owner"
        )
        let deadline = deadlineFromNow(seconds: 2)
        while !events.withLock({ $0.contains("connected") }), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let second = await server.beginPairing(mode: .qrCode)
        for (client, refusal) in [(guest, NetworkAdapterError.hostBusy), (late, .pairingTokenReplayed)] {
            await #expect(throws: refusal) {
                _ = try await client.pair(
                    host: "127.0.0.1",
                    port: port,
                    hostPublicKey: hostKey.publicKey,
                    preSharedKey: second.preSharedKey,
                    clientName: "Guest"
                )
            }
        }
        #expect(events.withLock { $0 } == [
            "started \(first.offerID)", "connected", "started \(second.offerID)", "failed \(second.offerID)"
        ])
    }

    @Test("Ending pairing during an in-flight manual SAS prompt rejects the pairing")
    func endPairingRejectsInFlightManualSAS() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let manualGate = PairingApprovalGate()
        await manualGate.armHold()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            manualSASVerifier: { _ in
                await manualGate.waitForDecision()
            }
        )
        let port = try await server.listen(port: 0)
        defer { Task { await server.stop() } }

        let manualTicket = await server.beginPairing(mode: .manualDetails)
        let client = ClientQuicTransport()
        defer { Task { await client.close() } }
        let pairTask = Task {
            try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: manualTicket.preSharedKey,
                clientName: "Dismissed Manual Client"
            )
        }
        let entered = await manualGate.waitForCount(1)
        #expect(entered)
        await server.endPairing()
        await manualGate.resume(true)

        await #expect(throws: NetworkAdapterError.manualVerificationDenied) {
            _ = try await pairTask.value
        }
        #expect(try await peerStore.loadPeers().isEmpty)
    }

    @Test("Pure PairingRegistryState transitions supersede, expire, replay, and clear offers without side effects")
    func purePairingRegistryStateTransitions() {
        let uptime = ContinuousClock.now
        let first = PairingTicket(preSharedKey: .generate(), expiresAtUnixSeconds: 200, mode: .qrCode)
        let second = PairingTicket(preSharedKey: .generate(), expiresAtUnixSeconds: 210, mode: .manualDetails)
        let third = PairingTicket(preSharedKey: .generate(), expiresAtUnixSeconds: 220, mode: .qrCode)

        let afterFirst = PairingRegistryState().issuing(first)
        #expect(afterFirst.isOfferCurrent(first.offerID))

        let afterSecond = afterFirst.issuing(second)
        #expect(!afterSecond.isOfferCurrent(first.offerID))
        #expect(afterSecond.isOfferCurrent(second.offerID))
        let staleConsume = afterSecond.consuming(ticketID: first.ticketID, nowUnixSeconds: 150, monotonicNow: uptime)
        #expect(staleConsume.result == .failure(.pairingNotActive))
        #expect(staleConsume.next == afterSecond)

        let validConsume = afterSecond.consuming(ticketID: second.ticketID, nowUnixSeconds: 150, monotonicNow: uptime)
        #expect(validConsume.result == .success(second))
        #expect(validConsume.next.isOfferCurrent(second.offerID))

        let replayConsume = validConsume.next.consuming(
            ticketID: second.ticketID,
            nowUnixSeconds: 151,
            monotonicNow: uptime
        )
        #expect(replayConsume.result == .failure(.pairingTokenReplayed))
        #expect(replayConsume.next == validConsume.next)

        let dismissed = validConsume.next.issuing(third).invalidatingActiveTickets()
        #expect(!dismissed.isOfferCurrent(third.offerID))
        #expect(dismissed.invalidatingActiveTickets() == dismissed)
        #expect(
            dismissed.consuming(ticketID: third.ticketID, nowUnixSeconds: 152, monotonicNow: uptime).result
                == .failure(.pairingNotActive)
        )
        #expect(
            dismissed.consuming(ticketID: second.ticketID, nowUnixSeconds: 152, monotonicNow: uptime).result
                == .failure(.pairingTokenReplayed)
        )

        let expiredConsume = PairingRegistryState().issuing(first).consuming(
            ticketID: first.ticketID,
            nowUnixSeconds: first.expiresAtUnixSeconds,
            monotonicNow: uptime
        )
        #expect(expiredConsume.result == .failure(.pairingTokenExpired))
        #expect(!expiredConsume.next.isOfferCurrent(first.offerID))
        #expect(
            expiredConsume.next.consuming(ticketID: first.ticketID, nowUnixSeconds: 150, monotonicNow: uptime).result
                == .failure(.pairingTokenReplayed)
        )

        let purged = PairingRegistryState().issuing(first).purgingExpired(
            nowUnixSeconds: first.expiresAtUnixSeconds,
            monotonicNow: uptime
        )
        #expect(!purged.isOfferCurrent(first.offerID))
        #expect(
            purged.consuming(ticketID: first.ticketID, nowUnixSeconds: 150, monotonicNow: uptime).result
                == .failure(.pairingNotActive)
        )
    }
}

private extension PairingTicketInvalidationTests {
    func assertRegistryIgnoresStaleOwnerGenerations() async throws {
        let registry = PairingRegistry()
        let ownerID = UUID()
        let gen2 = await registry.issueTicket(
            mode: .qrCode,
            nowUnixSeconds: 1005,
            ttlSeconds: 120,
            owner: PairingTicketOwnerGeneration(ownerID: ownerID, generation: 2)
        )
        let staleGen1 = await registry.issueTicket(
            mode: .qrCode,
            nowUnixSeconds: 1006,
            ttlSeconds: 120,
            owner: PairingTicketOwnerGeneration(ownerID: ownerID, generation: 1)
        )
        await #expect(throws: NetworkAdapterError.pairingNotActive) {
            _ = try await registry.consume(ticketID: staleGen1.ticketID, nowUnixSeconds: 1007)
        }
        let consumedGen2 = try await registry.consume(ticketID: gen2.ticketID, nowUnixSeconds: 1007)
        #expect(consumedGen2 == gen2)

        await registry.invalidateActiveTickets(owner: PairingTicketOwnerGeneration(ownerID: ownerID, generation: 4))
        let staleGen3 = await registry.issueTicket(
            mode: .qrCode,
            nowUnixSeconds: 1008,
            ttlSeconds: 120,
            owner: PairingTicketOwnerGeneration(ownerID: ownerID, generation: 3)
        )
        await #expect(throws: NetworkAdapterError.pairingNotActive) {
            _ = try await registry.consume(ticketID: staleGen3.ticketID, nowUnixSeconds: 1009)
        }
    }

    func assertQuicPairFailsExpired(
        port: UInt16,
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey,
        clientName: String
    ) async throws {
        let client = ClientQuicTransport()
        defer { Task { await client.close() } }
        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostPublicKey,
                preSharedKey: preSharedKey,
                clientName: clientName
            )
        }
    }

    func assertQuickTunnelSupersededBeforeConsumeRejected(
        arbiter: HostSessionArbiter,
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        quickGate: PairingApprovalGate
    ) async throws {
        let superseded = await arbiter.beginPairing(mode: .qrCode)
        _ = await arbiter.beginPairing(mode: .qrCode)
        let lateClient = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        defer { Task { await lateClient.close() } }
        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await lateClient.pair(
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                ticketID: superseded.ticketID,
                preSharedKey: superseded.preSharedKey,
                clientName: "Superseded Quick Client"
            )
        }
        #expect(await quickGate.count() == 0)
    }

    func assertQuickTunnelInFlightRejectedOnSupersedeAndDismiss(
        arbiter: HostSessionArbiter,
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        quickGate: PairingApprovalGate
    ) async throws {
        for shouldDismiss in [false, true] {
            let ticket = await arbiter.beginPairing(mode: .qrCode)
            await quickGate.armHold()
            let targetCount = await quickGate.count() + 1
            let client = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
            defer { Task { await client.close() } }
            let pairTask = Task {
                try await client.pair(
                    endpoint: endpoint,
                    hostPublicKey: hostPublicKey,
                    ticketID: ticket.ticketID,
                    preSharedKey: ticket.preSharedKey,
                    clientName: shouldDismiss ? "Dismissed Quick Client" : "Superseded Quick Client"
                )
            }
            let entered = await quickGate.waitForCount(targetCount)
            #expect(entered)
            if shouldDismiss {
                await arbiter.endPairing()
            } else {
                _ = await arbiter.beginPairing(mode: .manualDetails)
            }
            await quickGate.resume(true)
            await #expect(throws: NetworkAdapterError.quickTunnelApprovalDenied) {
                _ = try await pairTask.value
            }
        }
    }

    func assertManualDetailsOverQuickTunnelChecksOfferLifecycle(
        arbiter: HostSessionArbiter,
        endpoint: DualWebSocketEndpoint,
        hostPublicKey: NoisePublicKey,
        gates: (manual: PairingApprovalGate, quick: PairingApprovalGate),
        peerStore: InMemoryPeerStore
    ) async throws {
        await gates.manual.resetAllowImmediately()
        await gates.quick.armHold()
        let supersededManual = await arbiter.beginPairing(mode: .manualDetails)
        let quickTarget = await gates.quick.count() + 1
        let staleClient = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        defer { Task { await staleClient.close() } }
        let staleTask = Task {
            try await staleClient.pair(
                endpoint: endpoint,
                hostPublicKey: hostPublicKey,
                ticketID: supersededManual.ticketID,
                preSharedKey: supersededManual.preSharedKey,
                clientName: "Manual Quick Superseded"
            )
        }
        #expect(await gates.quick.waitForCount(quickTarget))
        _ = await arbiter.beginPairing(mode: .qrCode)
        await gates.quick.resume(true)
        await #expect(throws: NetworkAdapterError.quickTunnelApprovalDenied) {
            _ = try await staleTask.value
        }
        #expect(try await peerStore.loadPeers().isEmpty)

        await gates.quick.resetAllowImmediately()
        let validManual = await arbiter.beginPairing(mode: .manualDetails)
        let validClient = ClientDualWebSocketTransport(clientStaticKey: NoisePrivateKey())
        defer { Task { await validClient.close() } }
        let handshake = try await validClient.pair(
            endpoint: endpoint,
            hostPublicKey: hostPublicKey,
            ticketID: validManual.ticketID,
            preSharedKey: validManual.preSharedKey,
            clientName: "Valid Manual Quick Client"
        )
        #expect(handshake.shortAuthenticationString.count == 6)
        #expect(try await peerStore.loadPeers().count == 1)
    }
}
