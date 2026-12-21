import CryptoKit
import CryptoNoise
import Foundation
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("HostQuicServer Default Tailnet Policy Fail-Closed", .loopbackNetwork, .serialized, .timeLimit(.minutes(1)))
struct HostQuicServerDefaultPolicyTests {
    @Test(
        "Default HostQuicServer fails closed with nil peer policy [control:aud11-quic-default-fail-closed]"
    )
    func defaultHostQuicServerFailsClosedWithoutPermissivePolicy() async throws {
        let hostKey = NoisePrivateKey()
        let guestKey = NoisePrivateKey()
        let ownerKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(
                id: String(guestKey.publicKey.hexString.prefix(16)),
                name: "Guest iPhone",
                publicKey: guestKey.publicKey,
                pairedAtUnixSeconds: 100
            ),
            PairedPeer(
                id: String(ownerKey.publicKey.hexString.prefix(16)),
                name: "Owner iPhone",
                publicKey: ownerKey.publicKey,
                pairedAtUnixSeconds: 101
            )
        ])
        let defaultServer = HostQuicServer(hostStaticKey: hostKey, peerStore: peerStore)
        let arbiter = await defaultServer.arbiter
        #expect(await arbiter.tailscalePeerPolicy == nil)

        let driver = FakeTailnetNodeDriver(relaySources: everyLoopbackPort(from: "100.80.12.20"))
        let verifier = makeDefaultPolicyVerifier()
        let relayServer = HostQuicServer(
            arbiter: arbiter,
            configuration: HostQuicConfiguration(),
            ingress: .tailnetRelay(driver)
        )
        let relayPort = try await relayServer.listen()
        do {
            try await assertDefaultPolicyAdmitsOnlyUntaggedSigner(
                arbiter: arbiter,
                driver: driver,
                verifier: verifier,
                relayPort: relayPort,
                keys: DefaultPolicyPeerKeys(host: hostKey.publicKey, guest: guestKey, owner: ownerKey)
            )
            await relayServer.stop()
            await defaultServer.stop()
        } catch {
            await relayServer.stop()
            await defaultServer.stop()
            throw error
        }
    }
}

private func makeDefaultPolicyVerifier() -> StubTailnetPeerVerifier {
    StubTailnetPeerVerifier(
        whoisByAddress: [
            "100.80.12.20": .success(
                TailscalePeerIdentity(nodeID: "GUESTNODE1", loginName: "guest@example.com", isOnline: true)
            ),
            "100.80.12.21": .success(
                TailscalePeerIdentity(nodeID: "OWNERNODE1", loginName: "owner@example.com", isOnline: true)
            )
        ]
    )
}

private struct DefaultPolicyPeerKeys: Sendable {
    let host: NoisePublicKey
    let guest: NoisePrivateKey
    let owner: NoisePrivateKey
}

private func assertDefaultPolicyAdmitsOnlyUntaggedSigner(
    arbiter: HostSessionArbiter,
    driver: FakeTailnetNodeDriver,
    verifier: StubTailnetPeerVerifier,
    relayPort: UInt16,
    keys: DefaultPolicyPeerKeys
) async throws {
    let deniedError = NetworkAdapterError.tailscalePeerDenied("remote Tailscale peer denied by host policy")
    await arbiter.setTailnetPeerVerifier(verifier, signerLoginName: nil)
    try await ClientQuicTransport(clientStaticKey: keys.guest).withCleanup { guestClient in
        await #expect(throws: deniedError) {
            _ = try await guestClient.connect(host: "127.0.0.1", port: relayPort, hostPublicKey: keys.host)
        }
    }
    #expect(await arbiter.activeSessionID == nil)

    await arbiter.setTailnetPeerVerifier(verifier, signerLoginName: "owner@example.com")
    try await ClientQuicTransport(clientStaticKey: keys.guest).withCleanup { guestClient in
        await #expect(throws: deniedError) {
            _ = try await guestClient.connect(host: "127.0.0.1", port: relayPort, hostPublicKey: keys.host)
        }
    }
    #expect(await arbiter.activeSessionID == nil)

    driver.reassignRelaySources(everyLoopbackPort(from: "100.80.12.21"))
    try await ClientQuicTransport(clientStaticKey: keys.owner).withCleanup { ownerClient in
        _ = try await ownerClient.connect(host: "127.0.0.1", port: relayPort, hostPublicKey: keys.host)
        #expect(await arbiter.activeTransportKind == .tailscaleDirect)
    }
}
