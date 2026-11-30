import CryptoNoise
import Foundation
import Network
import Testing
@testable import NetworkAdapters

@Suite("Bonjour, Ephemeral Identity, and Single-Use Pairing Registry")
struct AuthenticationAndPairingTests {
    @Test("EphemeralQuicIdentity produces an in-memory SecIdentity and DER certificate")
    func ephemeralQuicIdentityGeneratesInMemory() throws {
        let identity = try EphemeralQuicIdentity.generate(commonName: "vetro-test.local")
        #expect(!identity.certificateDER.isEmpty)
        #expect(sec_identity_create(identity.secIdentity) != nil)
    }

    @Test("BonjourHostAdvertisement TXT record round-trips host fingerprint and port")
    func bonjourTXTRecordRoundTrips() {
        let hostKey = NoisePrivateKey().publicKey
        let advertisement = BonjourHostAdvertisement(hostName: "Studio Mac", hostPublicKey: hostKey, port: 7443)
        let parsed = BonjourHostAdvertisement.parse(
            serviceName: "Studio Mac",
            txtRecord: advertisement.makeTXTRecord()
        )
        #expect(parsed == advertisement)

        let serviceEndpoint = NWEndpoint.service(
            name: "Studio Mac",
            type: BonjourHostAdvertisement.serviceType,
            domain: "local.",
            interface: nil
        )
        let discovered = DiscoveredLocalHost.from(endpoint: serviceEndpoint, txtRecord: advertisement.makeTXTRecord())
        #expect(discovered?.endpoint == serviceEndpoint)
        #expect(discovered?.serviceName == "Studio Mac")
        #expect(discovered?.port == 7443)
    }

    @Test("BonjourHostAdvertisement rejects malformed or unsupported TXT versions")
    func bonjourTXTRecordRejectsInvalidRecords() {
        var wrongVersion = NWTXTRecord()
        wrongVersion["v"] = "99"
        wrongVersion["fp"] = "abcdef0123456789"
        wrongVersion["p"] = "7443"
        #expect(BonjourHostAdvertisement.parse(serviceName: "Mac", txtRecord: wrongVersion) == nil)

        var zeroPort = NWTXTRecord()
        zeroPort["v"] = "1"
        zeroPort["fp"] = "abcdef0123456789"
        zeroPort["p"] = "0"
        #expect(BonjourHostAdvertisement.parse(serviceName: "Mac", txtRecord: zeroPort) == nil)
    }

    @Test(
        "PairingRegistry rejects expired and replayed PSKs [control:pairing-ttl-replay]"
    )
    func pairingRegistryEnforcesTTLAndSingleUse() async throws {
        let registry = PairingRegistry()
        let ticket = await registry.issueTicket(mode: .qrCode, nowUnixSeconds: 1000, ttlSeconds: 120)
        #expect(ticket.expiresAtUnixSeconds == 1120)
        #expect(ticket.mode.requiresManualSASConfirmation == false)

        let consumed = try await registry.consume(ticketID: ticket.ticketID, nowUnixSeconds: 1119)
        #expect(consumed == ticket)

        await #expect(throws: NetworkAdapterError.pairingTokenReplayed) {
            _ = try await registry.consume(ticketID: ticket.ticketID, nowUnixSeconds: 1119)
        }

        let expiringTicket = await registry.issueTicket(mode: .manualDetails, nowUnixSeconds: 2000, ttlSeconds: 120)
        #expect(expiringTicket.mode.requiresManualSASConfirmation == true)

        await #expect(throws: NetworkAdapterError.pairingTokenExpired) {
            _ = try await registry.consume(ticketID: expiringTicket.ticketID, nowUnixSeconds: 2120)
        }

        await #expect(throws: NetworkAdapterError.pairingTokenReplayed) {
            _ = try await registry.consume(ticketID: expiringTicket.ticketID, nowUnixSeconds: 2050)
        }
    }

    @Test("InMemoryPeerStore fails cleanly on injected persistence error without leaving partial peers")
    func inMemoryPeerStoreRejectsWriteFailureCleanly() async throws {
        let store = InMemoryPeerStore()
        await store.setInjectedSaveError(.peerPersistenceFailed("disk full"))
        let peer = PairedPeer(
            id: "client-1",
            name: "Alex iPhone",
            publicKey: NoisePrivateKey().publicKey,
            pairedAtUnixSeconds: 1700
        )

        await #expect(throws: NetworkAdapterError.peerPersistenceFailed("disk full")) {
            try await store.savePeer(peer)
        }
        let saved = try await store.loadPeers()
        #expect(saved.isEmpty)
    }
}
