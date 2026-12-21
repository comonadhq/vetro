import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
import TransportCore
@testable import NetworkAdapters

@Suite("Host Tailscale Displaced Session Policy Rollback", .loopbackNetwork, .timeLimit(.minutes(1)))
struct HostTailscalePolicyRollbackTests {
    private static let whoisTimeoutPastSuiteTimeLimitSeconds: TimeInterval = 120

    @Test("Policy denial during same-key LAN reconnect ready send prevents rollback of displaced Tailscale session")
    func policyDenialDuringDisplacedLANReconnectPreventsRestoringTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "alice@example.com")
        try await fixture.withTeardown {
            let lanReconnect = Task {
                try await fixture.lanClient.connect(
                    host: "127.0.0.1",
                    port: fixture.port,
                    hostPublicKey: fixture.hostKey.publicKey
                )
            }
            let entered = await fixture.readyGate.waitUntilEntered()
            #expect(entered)
            #expect(await fixture.server.activeConnection?.transportKind == .localNetwork)

            await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
            await fixture.readyGate.release()

            let outcome = await lanReconnect.result
            if case .success = outcome {
                Issue.record("Expected gated LAN reconnect ready send to fail")
            }
            #expect(await fixture.server.activeSessionID == nil)
            #expect(await fixture.server.activePeerPublicKey == nil)
        }
    }

    @Test("Offline whois during same-key LAN reconnect ready send prevents rollback of displaced Tailscale session")
    func offlineWhoisDuringDisplacedLANReconnectPreventsRestoringTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        try await fixture.withTeardown {
            let lanReconnect = Task {
                try await fixture.lanClient.connect(
                    host: "127.0.0.1",
                    port: fixture.port,
                    hostPublicKey: fixture.hostKey.publicKey
                )
            }
            let entered = await fixture.readyGate.waitUntilEntered()
            #expect(entered)
            #expect(await fixture.server.activeConnection?.transportKind == .localNetwork)

            await fixture.verifier.setIdentity(
                for: "100.80.12.10",
                identity: TailscalePeerIdentity(nodeID: "node-1", loginName: "owner@example.com", isOnline: false)
            )
            await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
            await fixture.readyGate.release()

            let outcome = await lanReconnect.result
            if case .success = outcome {
                Issue.record("Expected gated LAN reconnect ready send to fail")
            }
            #expect(await fixture.server.activeSessionID == nil)
            #expect(await fixture.server.activePeerPublicKey == nil)
        }
    }

    @Test("Valid policy recheck during same-key LAN reconnect ready send still restores Tailscale session on rollback")
    func allowedPolicyRecheckDuringDisplacedLANReconnectRestoresTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        try await fixture.withTeardown {
            let lanReconnect = Task {
                try await fixture.lanClient.connect(
                    host: "127.0.0.1",
                    port: fixture.port,
                    hostPublicKey: fixture.hostKey.publicKey
                )
            }
            let entered = await fixture.readyGate.waitUntilEntered()
            #expect(entered)
            #expect(await fixture.server.activeConnection?.transportKind == .localNetwork)

            await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
            await fixture.readyGate.release()

            let outcome = await lanReconnect.result
            if case .success = outcome {
                Issue.record("Expected gated LAN reconnect ready send to fail")
            }
            #expect(await fixture.server.activeSessionID == fixture.initialSessionID)
            #expect(await fixture.server.activeConnection?.transportKind == .tailscaleDirect)
            #expect(await fixture.server.activePeerPublicKey == fixture.clientKey.publicKey)
        }
    }

    @Test("Overlapping older policy update does not evict a displaced Tailscale session refreshed by a newer update")
    func overlappingPolicyUpdateDoesNotEvictFreshlyAuthorizedDisplacedTailscaleSession() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(
            loginName: "alice@example.com",
            secondRemoteAddress: "100.80.12.11",
            extraIdentities: [
                "100.80.12.11": TailscalePeerIdentity(nodeID: "node-2", loginName: "bob@example.com", isOnline: true)
            ]
        )
        let whoisGate = ReadyDeliveryGate()
        try await fixture.withTeardown {
            try await whoisGate.releasingOnExit {
                let secondReconnect = Task {
                    try await fixture.lanClient.connect(
                        host: "127.0.0.1",
                        port: fixture.port,
                        hostPublicKey: fixture.hostKey.publicKey
                    )
                }
                #expect(await fixture.readyGate.waitUntilEntered())

                await fixture.verifier.armGate(for: "100.80.12.11", gate: whoisGate)
                let olderPolicyUpdate = Task {
                    await fixture.server.setTailscalePeerPolicy(.allowedLogins([
                        "alice@example.com",
                        "bob@example.com"
                    ]))
                }
                #expect(await whoisGate.waitUntilEntered())

                await fixture.verifier.setIdentity(
                    for: "100.80.12.10",
                    identity: TailscalePeerIdentity(nodeID: "node-1", loginName: "bob@example.com", isOnline: true)
                )
                await fixture.server.setTailscalePeerPolicy(.allowedLogins(["alice@example.com", "bob@example.com"]))
                await fixture.server.setTailscalePeerPolicy(.allowedLogins(["bob@example.com"]))

                await whoisGate.release()
                await olderPolicyUpdate.value

                await fixture.readyGate.release()
                let outcome = await secondReconnect.result
                if case .success = outcome {
                    Issue.record("Expected gated reconnect ready send to fail")
                }
                #expect(await fixture.server.activeSessionID == fixture.initialSessionID)
                #expect(await fixture.server.activeConnection?.transportKind == .tailscaleDirect)
            }
        }
    }

    @Test("Removing the peer verifier disconnects active Tailscale sessions and prevents displaced rollback")
    func removingPeerVerifierDisconnectsActiveAndDisplacedTailscaleSessions() async throws {
        let activeFixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        try await activeFixture.withTeardown {
            await activeFixture.server.setTailnetPeerVerifier(nil)
            #expect(await activeFixture.server.activeSessionID == nil)
            #expect(await activeFixture.server.activePeerPublicKey == nil)
        }

        let displacedFixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        try await displacedFixture.withTeardown {
            let lanReconnect = Task {
                try await displacedFixture.lanClient.connect(
                    host: "127.0.0.1",
                    port: displacedFixture.port,
                    hostPublicKey: displacedFixture.hostKey.publicKey
                )
            }
            #expect(await displacedFixture.readyGate.waitUntilEntered())
            await displacedFixture.server.setTailnetPeerVerifier(nil)
            await displacedFixture.readyGate.release()
            _ = await lanReconnect.result
            #expect(await displacedFixture.server.activeSessionID == nil)
            #expect(await displacedFixture.server.activePeerPublicKey == nil)
        }
    }

    @Test("Removing the peer verifier cancels an in-flight policy revalidation whois lookup")
    func peerVerifierRemovalCancelsInFlightPolicyRevalidationWhoisTask() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        let whoisGate = ReadyDeliveryGate()
        try await fixture.withTeardown {
            try await whoisGate.releasingOnExit {
                await fixture.verifier.armGate(for: "100.80.12.10", gate: whoisGate)
                let revalidation = Task {
                    await fixture.server.setTailscalePeerPolicy(.allowedLogins(["owner@example.com"]))
                }
                #expect(await whoisGate.waitUntilEntered())

                await fixture.server.setTailnetPeerVerifier(nil)
                #expect(await whoisGate.waitUntilCancelled())
                await revalidation.value
                #expect(await fixture.server.activeSessionID == nil)
            }
        }
    }

    @Test("Removing and replacing the peer verifier during a loadPeers wait rejects the stale whois identity")
    func peerVerifierRemovedAndReplacedDuringHandshakeSuspensionRejectsStaleIdentity() async throws {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = GatedPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        await peerStore.armGate(on: .loadPeers)
        let firstVerifier = MutableWhoisPeerVerifier(identities: [
            "100.80.12.10": TailscalePeerIdentity(nodeID: "node-1", loginName: "owner@example.com", isOnline: true)
        ])
        let secondVerifier = MutableWhoisPeerVerifier(identities: [:])
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            tailnetPeerVerifier: firstVerifier,
            tailscalePeerPolicy: .allowedLogins(["owner@example.com"])
        )
        let driver = FakeTailnetNodeDriver(relaySources: everyLoopbackPort(from: "100.80.12.10"))
        let server = HostQuicServer(
            arbiter: arbiter,
            configuration: HostQuicConfiguration(),
            ingress: .tailnetRelay(driver)
        )
        let port = try await server.listen(port: 0)
        let client = ClientQuicTransport(clientStaticKey: clientKey)
        let reconnect = Task {
            try await client.connect(host: "127.0.0.1", port: port, hostPublicKey: hostKey.publicKey)
        }
        await peerStore.waitUntilGateEntered()
        await server.setTailnetPeerVerifier(nil)
        await server.setTailnetPeerVerifier(secondVerifier)
        await peerStore.releaseGate()

        let outcome = await reconnect.result
        if case .success = outcome {
            Issue.record("Expected reconnect with stale verifier identity to be rejected")
        }
        #expect(await server.activeSessionID == nil)
        await client.close()
        await server.stop()
        await arbiter.stopAll()
    }

    @Test("Replacing the peer verifier immediately evicts active Tailscale sessions and blocks frame exchange")
    func replacingPeerVerifierImmediatelyEvictsActiveTailscaleSessionBeforeFrameExchange() async throws {
        let fixture = try await makeDisplacedTailscaleFixture(loginName: "owner@example.com")
        let replacementVerifier = MutableWhoisPeerVerifier(identities: [:])
        try await fixture.withTeardown {
            await fixture.server.setTailnetPeerVerifier(replacementVerifier)
            #expect(await replacementVerifier.whoisCallCount == 0)
            #expect(await fixture.server.activeSessionID == nil)
            #expect(await fixture.server.activePeerPublicKey == nil)

            let payload = try ControlMessage.ping(timestampMs: 42).encode()
            let frame = try WireFrame(channel: .control, payload: payload)
            await #expect(throws: NetworkAdapterError.connectionClosed) {
                try await fixture.server.sendFrame(frame, forSession: fixture.initialSessionID)
            }
        }
    }

    private func makeDisplacedTailscaleFixture(
        loginName: String,
        secondRemoteAddress: String = "192.168.1.50",
        extraIdentities: [String: TailscalePeerIdentity] = [:]
    ) async throws -> DisplacedTailscaleFixture {
        var identities = extraIdentities
        identities["100.80.12.10"] = TailscalePeerIdentity(nodeID: "node-1", loginName: loginName, isOnline: true)
        return try await DisplacedTailscaleFixture.start(
            identities: identities,
            secondRemoteAddress: secondRemoteAddress,
            whoisTimeoutSeconds: Self.whoisTimeoutPastSuiteTimeLimitSeconds
        )
    }
}

private struct DisplacedTailscaleFixture: Sendable {
    let hostKey: NoisePrivateKey
    let clientKey: NoisePrivateKey
    let arbiter: HostSessionArbiter
    let server: HostQuicServer
    let lanServer: HostQuicServer
    let verifier: MutableWhoisPeerVerifier
    let tailscaleClient: ClientQuicTransport
    let lanClient: ClientQuicTransport
    let readyGate: ReadyDeliveryGate
    let port: UInt16
    let initialSessionID: UUID

    static func start(
        identities: [String: TailscalePeerIdentity],
        secondRemoteAddress: String,
        whoisTimeoutSeconds: TimeInterval
    ) async throws -> DisplacedTailscaleFixture {
        let hostKey = NoisePrivateKey()
        let clientKey = NoisePrivateKey()
        let peerStore = InMemoryPeerStore(initialPeers: [
            PairedPeer(id: "c1", name: "Alex iPhone", publicKey: clientKey.publicKey, pairedAtUnixSeconds: 100)
        ])
        let verifier = MutableWhoisPeerVerifier(identities: identities)
        let arbiter = HostSessionArbiter(
            hostStaticKey: hostKey,
            peerStore: peerStore,
            tailnetPeerVerifier: verifier,
            tailscalePeerPolicy: .anyOnlineTailnetPeer,
            whoisTimeoutSeconds: whoisTimeoutSeconds
        )
        let driver = FakeTailnetNodeDriver(relaySources: everyLoopbackPort(from: "100.80.12.10"))
        let server = HostQuicServer(
            arbiter: arbiter,
            configuration: HostQuicConfiguration(),
            ingress: .tailnetRelay(driver)
        )
        let lanServer = HostQuicServer(arbiter: arbiter, remoteAddressExtractor: { _ in secondRemoteAddress })
        let tailscaleClient = ClientQuicTransport(clientStaticKey: clientKey)
        do {
            let relayPort = try await server.listen(port: 0)
            let lanPort = try await lanServer.listen(port: 0)
            _ = try await tailscaleClient.connect(host: "127.0.0.1", port: relayPort, hostPublicKey: hostKey.publicKey)
            let initialSessionID = try #require(await server.activeSessionID)
            try #require(await server.activeConnection?.transportKind == .tailscaleDirect)
            let secondPort = TailscaleAddressClassifier.isTailscaleIPAddress(secondRemoteAddress) ? relayPort : lanPort
            if secondPort == relayPort {
                driver.reassignRelaySources(everyLoopbackPort(from: secondRemoteAddress))
            }
            let readyGate = ReadyDeliveryGate()
            await server.setReadyDeliverySender { _, _ throws(NetworkAdapterError) in
                await readyGate.enterAndWait()
                throw .connectionClosed
            }
            return DisplacedTailscaleFixture(
                hostKey: hostKey,
                clientKey: clientKey,
                arbiter: arbiter,
                server: server,
                lanServer: lanServer,
                verifier: verifier,
                tailscaleClient: tailscaleClient,
                lanClient: ClientQuicTransport(clientStaticKey: clientKey),
                readyGate: readyGate,
                port: secondPort,
                initialSessionID: initialSessionID
            )
        } catch {
            await tailscaleClient.close()
            await lanServer.stop()
            await server.stop()
            await arbiter.stopAll()
            throw error
        }
    }

    func tearDown() async {
        await readyGate.release()
        await lanClient.close()
        await tailscaleClient.close()
        await lanServer.stop()
        await server.stop()
        await arbiter.stopAll()
    }

    func withTeardown<T>(_ body: () async throws -> T) async throws -> T {
        do {
            let value = try await body()
            await tearDown()
            return value
        } catch {
            await tearDown()
            throw error
        }
    }
}

actor ReadyDeliveryGate {
    private var entered = false
    private var cancelled = false
    private var released = false
    private var enteredWaiter: CheckedContinuation<Bool, Never>?
    private var cancelledWaiter: CheckedContinuation<Bool, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func enterAndWait() async {
        entered = true
        enteredWaiter?.resume(returning: true)
        enteredWaiter = nil
        guard !released, !Task.isCancelled else {
            if Task.isCancelled {
                markCancelled()
            }
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if released || cancelled || Task.isCancelled {
                    if Task.isCancelled {
                        markCancelled()
                    }
                    continuation.resume()
                } else {
                    releaseWaiter = continuation
                }
            }
        } onCancel: {
            Task { await self.markCancelled() }
        }
    }

    func waitUntilEntered() async -> Bool {
        if entered {
            return true
        }
        let timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            await self?.timeoutEnterWaiter()
        }
        let result = await withCheckedContinuation { continuation in
            if entered {
                continuation.resume(returning: true)
            } else {
                enteredWaiter = continuation
            }
        }
        timer.cancel()
        return result
    }

    func waitUntilCancelled() async -> Bool {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if cancelled || Task.isCancelled {
                    continuation.resume(returning: cancelled)
                } else {
                    cancelledWaiter = continuation
                }
            }
        } onCancel: {
            Task { await self.abandonCancelledWaiter() }
        }
    }

    func release() {
        released = true
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    func releasingOnExit<T>(_ body: () async throws -> T) async throws -> T {
        do {
            let value = try await body()
            release()
            return value
        } catch {
            release()
            throw error
        }
    }

    private func markCancelled() {
        cancelled = true
        cancelledWaiter?.resume(returning: true)
        cancelledWaiter = nil
        releaseWaiter?.resume()
        releaseWaiter = nil
    }

    private func timeoutEnterWaiter() {
        enteredWaiter?.resume(returning: false)
        enteredWaiter = nil
    }

    private func abandonCancelledWaiter() {
        cancelledWaiter?.resume(returning: false)
        cancelledWaiter = nil
        release()
    }
}
