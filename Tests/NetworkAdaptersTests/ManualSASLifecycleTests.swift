import CryptoNoise
import Foundation
import Testing
@testable import NetworkAdapters

private actor InvocationCounter {
    private var count = 0
    func record() {
        count += 1
    }

    func value() -> Int {
        count
    }
}

@Suite("Manual SAS Lifecycle Tests")
struct ManualSASLifecycleTests {
    @Test("Cancelling manual SAS expiry timer after approval never rejects a valid pairing")
    func manualSASApprovalSurvivesExpiryTimerCancellation() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            manualSASVerifier: { _ in true }
        )
        let port = try await server.listen(port: 0)

        for iteration in 0 ..< 5 {
            let ticket = await server.beginPairing(mode: .manualDetails, ttlSeconds: 60)
            let client = ClientQuicTransport()
            let sas = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                clientName: "Manual iPhone \(iteration)"
            )
            #expect(sas.count == 6)
            await client.close()
            try await server.revokePeer(publicKey: client.clientStaticKey.publicKey)
        }

        await server.stop()
    }

    @Test("Issuing a replacement pairing offer rejects an in-flight manual SAS approval")
    func replacementOfferRejectsSupersededManualSASApproval() async throws {
        actor VerifierGate {
            private var entered = false
            private var waiter: CheckedContinuation<Bool, Never>?

            func waitForDecision() async -> Bool {
                entered = true
                return await withCheckedContinuation { continuation in
                    waiter = continuation
                }
            }

            func hasEntered() -> Bool {
                entered
            }

            func resume(_ approved: Bool) {
                waiter?.resume(returning: approved)
                waiter = nil
            }
        }

        let gate = VerifierGate()
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            manualSASVerifier: { _ in
                await gate.waitForDecision()
            }
        )
        let port = try await server.listen(port: 0)
        let firstTicket = await server.beginPairing(mode: .manualDetails)

        let firstClient = ClientQuicTransport()
        let firstPairTask = Task {
            try await firstClient.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: firstTicket.preSharedKey,
                clientName: "Stale Manual Client"
            )
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while await !(gate.hasEntered()), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(await gate.hasEntered())

        _ = await server.beginPairing(mode: .qrCode)
        await gate.resume(true)

        await #expect(throws: NetworkAdapterError.manualVerificationDenied) {
            _ = try await firstPairTask.value
        }
        #expect(try await peerStore.loadPeers().isEmpty)

        await firstClient.close()
        await server.stop()
    }

    @Test("Replaced manual pairing ticket never invokes verifier or persists peer")
    func replacedManualTicketNeverInvokesVerifier() async throws {
        let counter = InvocationCounter()
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            manualSASVerifier: { _ in
                await counter.record()
                return true
            }
        )
        let port = try await server.listen(port: 0)
        let supersededTicket = await server.beginPairing(mode: .manualDetails)
        _ = await server.beginPairing(mode: .qrCode)

        let client = ClientQuicTransport()
        await #expect(throws: NetworkAdapterError.manualVerificationDenied) {
            _ = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: supersededTicket.preSharedKey,
                clientName: "Late Manual Client"
            )
        }
        #expect(await counter.value() == 0)
        #expect(try await peerStore.loadPeers().isEmpty)

        await client.close()
        await server.stop()
    }

    @Test("Reissuing a manual offer with the same PSK rejects an earlier consumed attempt before SAS")
    func reissuingManualOfferWithSamePSKRejectsEarlierConsumedAttempt() async throws {
        let counter = InvocationCounter()
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            manualSASVerifier: { _ in
                await counter.record()
                return true
            }
        )
        let port = try await server.listen(port: 0)
        let sharedPSK = NoisePreSharedKey.generate()
        _ = await server.beginPairing(mode: .manualDetails, preSharedKey: sharedPSK)

        let client = ClientQuicTransport()
        await #expect(throws: NetworkAdapterError.manualVerificationDenied) {
            _ = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: sharedPSK,
                clientName: "Old Same-PSK Client",
                onProvisionalSAS: { _ in
                    _ = await server.beginPairing(mode: .manualDetails, preSharedKey: sharedPSK)
                }
            )
        }
        #expect(await counter.value() == 0)
        #expect(try await peerStore.loadPeers().isEmpty)

        await client.close()
        await server.stop()
    }
}
