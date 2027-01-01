import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Typed details wait for the owner of the Mac", .loopbackNetwork, .timeLimit(.minutes(1)))
struct TypedPairingWaitTests {
    @Test("An approval after a quiet time still pairs [control:quic-late-approval]")
    func approvalAfterAQuietTimeStillPairs() async throws {
        let hostKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            manualSASVerifier: { _ in
                try? await Task.sleep(for: .milliseconds(1900))
                return !Task.isCancelled
            }
        )
        defer { Task { await server.stop() } }
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .manualDetails)
        let client = ClientQuicTransport(idleTimeoutSeconds: 1.5)
        defer { Task { await client.close() } }

        _ = try await client.pair(
            host: "127.0.0.1",
            port: port,
            hostPublicKey: hostKey.publicKey,
            preSharedKey: ticket.preSharedKey,
            approvalWait: PairingApprovalWait(seconds: 10, pingSeconds: 1)
        ) { _ in }

        #expect(try await peerStore.loadPeers().count == 1)
    }

    @Test("A Mac that never answers ends the pairing at the limit of the wait [control:quic-wait-limit]")
    func macThatNeverAnswersEndsAtTheLimit() async throws {
        let hostKey = NoisePrivateKey()
        let server = HostQuicServer(
            hostStaticKey: hostKey,
            peerStore: InMemoryPeerStore(),
            manualSASVerifier: { _ in
                try? await Task.sleep(for: .seconds(8))
                return false
            }
        )
        defer { Task { await server.stop() } }
        let port = try await server.listen(port: 0)
        let ticket = await server.beginPairing(mode: .manualDetails)
        let client = ClientQuicTransport()

        await #expect(throws: NetworkAdapterError.requestTimedOut) {
            _ = try await client.pair(
                host: "127.0.0.1",
                port: port,
                hostPublicKey: hostKey.publicKey,
                preSharedKey: ticket.preSharedKey,
                approvalWait: PairingApprovalWait(seconds: 0.4, pingSeconds: 1)
            ) { _ in }
        }
    }
}
