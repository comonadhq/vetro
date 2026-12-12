import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@Suite("Client Power Controls, Sleep No-Redial, and Revoke Reason Text Tests")
@MainActor
struct ClientPowerControlTests {
    @Test("More menu exposes Lock and Sleep only with input enabled and full Host access")
    func moreMenuGatesLockAndSleepOnInputAndFullAccess() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = GatedOrderTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["127.0.0.1:47800"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        _ = try await hostStore.saveHost(host)
        await store.loadPairedHosts()
        try await store.connect(to: host, preferredRoute: .localNetwork(host: "127.0.0.1", port: 47800))
        try await waitUntilPowerCondition { store.connectionState.isConnected }

        #expect(store.canControlHostPower == true)

        store.presentSleepConfirmation()
        #expect(store.isSleepConfirmationPresented == true)
        store.dismissSleepConfirmation()
        #expect(store.isSleepConfirmationPresented == false)

        let lockRequestID = try #require(await store.requestLockMac())
        let lockResult = PowerActionResult(requestID: lockRequestID, action: .lock, status: .done)
        try await transport.enqueueInbound(WireFrame(
            channel: .control,
            payload: ControlMessage.powerActionResult(lockResult).encode()
        ))
        try await waitUntilPowerCondition { store.lastPowerActionNotice == "Mac locked." }

        store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: false)
        #expect(store.canControlHostPower == false)

        store.connectionState = .connected(hostName: "Studio Mac", displays: [], hostInputEnabled: true)
        store.activeHostAccessLevel = .readOnlyDueToTierLimit
        #expect(store.canControlHostPower == false)
        #expect(await store.requestLockMac() == nil)
        #expect(await store.requestSleepMac() == nil)

        await store.disconnect(reason: "test complete")
    }

    @Test("Done sleep stops automatic failover with 0 redials [control:client-power-menu-and-sleep-no-redial]")
    func doneSleepPreventsAutomaticRedial() async throws {
        let probeCount = Mutex(0)
        let (store, transport) = try await connectFailoverProbeStore {
            probeCount.withLock { $0 += 1 }
        }
        let receiveLoop = try #require(store.receiveLoopTask)
        let sleepRequestID = try #require(await store.requestSleepMac())
        let doneResult = PowerActionResult(requestID: sleepRequestID, action: .sleep, status: .done)
        try await transport.enqueueInbound(WireFrame(
            channel: .control,
            payload: ControlMessage.powerActionResult(doneResult).encode()
        ))
        try await waitUntilPowerCondition { store.lastPowerActionNotice == "Mac is going to sleep." }

        await transport.simulateTransportDrop()
        try await waitUntilPowerCondition { store.connectionState == .disconnected }
        await receiveLoop.value
        #expect(probeCount.withLock { $0 } == 0)
        #expect(store.failoverStatus == .idle)
    }

    @Test(
        "The last sleep result before a drop determines whether the Client redials",
        arguments: [PowerActionStatus.done, .failed]
    )
    func sleepResultImmediatelyBeforeDrop(_ status: PowerActionStatus) async throws {
        let probeCount = Mutex(0)
        let (store, transport) = try await connectFailoverProbeStore {
            probeCount.withLock { $0 += 1 }
        }
        let requestID = try #require(await store.requestSleepMac())
        let receiveLoop = try #require(store.receiveLoopTask)
        let result = PowerActionResult(requestID: requestID, action: .sleep, status: status)
        try await transport.enqueueSleepResultAndDrop(result)

        if status == .done {
            try await waitUntilPowerCondition { store.connectionState == .disconnected }
            await receiveLoop.value
            #expect(probeCount.withLock { $0 } == 0)
            #expect(store.failoverStatus == .idle)
        } else {
            try await waitUntilPowerCondition { probeCount.withLock { $0 } > 0 }
            store.cancelFailover()
        }
    }

    @Test("Sleep confirmation blocks drop and path-loss redials until matching failure")
    func sleepConfirmationBlocksDropAndPathLossRedialsUntilFailure() async throws {
        let probeCount = Mutex(0)
        let incrementProbe: @Sendable () -> Void = { probeCount.withLock { $0 += 1 } }

        let (earlyStore, earlyTransport) = try await connectFailoverProbeStore(onProbe: incrementProbe)
        _ = try #require(await earlyStore.requestSleepMac())
        await earlyTransport.simulateTransportDrop()
        try await waitUntilPowerCondition { earlyStore.connectionState == .disconnected }
        try await Task.sleep(for: .milliseconds(50))
        #expect(probeCount.withLock { $0 } == 0)
        #expect(earlyStore.failoverStatus == .idle)

        let (pathLossStore, pathLossTransport) = try await connectFailoverProbeStore(onProbe: incrementProbe)
        let sleepID = try #require(await pathLossStore.requestSleepMac())
        try await pathLossTransport.enqueueInbound(WireFrame(
            channel: .control,
            payload: ControlMessage.powerActionResult(
                PowerActionResult(requestID: sleepID, action: .sleep, status: .done)
            ).encode()
        ))
        try await waitUntilPowerCondition { pathLossStore.lastPowerActionNotice == "Mac is going to sleep." }
        await pathLossStore.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        try await waitUntilPowerCondition { pathLossStore.connectionState == .disconnected }
        try await Task.sleep(for: .milliseconds(50))
        #expect(probeCount.withLock { $0 } == 0)
        #expect(pathLossStore.failoverStatus == .idle)

        let (refusedStore, refusedTransport) = try await connectFailoverProbeStore(onProbe: incrementProbe)
        let refusedID = try #require(await refusedStore.requestSleepMac())
        try await refusedTransport.enqueueInbound(WireFrame(
            channel: .control,
            payload: ControlMessage.powerActionResult(
                PowerActionResult(requestID: refusedID, action: .sleep, status: .failed)
            ).encode()
        ))
        try await waitUntilPowerCondition { refusedStore.lastPowerActionNotice == "Could not put this Mac to sleep." }
        await refusedTransport.simulateTransportDrop()
        try await waitUntilPowerCondition { probeCount.withLock { $0 } > 0 }
        refusedStore.cancelFailover()
    }

    @Test("Concurrent path loss during sleep teardown starts 0 automatic redials")
    func concurrentPathLossDuringSleepTeardownStartsZeroRedials() async throws {
        let probeCount = Mutex(0)
        let (store, _) = try await connectFailoverProbeStore {
            probeCount.withLock { $0 += 1 }
        }
        let token = store.activeSessionToken
        _ = try #require(await store.requestSleepMac())

        let dropTask = Task { @MainActor in
            await store.tearDownDroppedSession(reason: "drop", token: token, allowAutoFailover: true)
        }
        await Task.yield()
        await store.handleNetworkPathChange(NetworkPathSnapshot(isSatisfied: true, kind: .cellular))
        await dropTask.value

        try await Task.sleep(for: .milliseconds(50))
        #expect(probeCount.withLock { $0 } == 0)
        #expect(store.failoverStatus == .idle)
        #expect(store.connectionState == .disconnected)
    }

    private func connectFailoverProbeStore(
        onProbe: @escaping @Sendable () -> Void
    ) async throws -> (WorkspaceStore, GatedOrderTransport) {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["192.168.1.30:47800"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        _ = try await hostStore.saveHost(host)
        let transport = GatedOrderTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            connectionCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                onProbe()
                return 5
            },
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        try await store.connect(to: host, preferredRoute: .localNetwork(host: "192.168.1.30", port: 47800))
        try await waitUntilPowerCondition { store.connectionState.isConnected }
        return (store, transport)
    }

    @Test("Every RevokeSessionReason maps to Client copy [control:client-revoke-reason-copy]")
    func revokeReasonCodesMapToExpectedClientCopy() async throws {
        for reason in RevokeSessionReason.allCases {
            #expect(!String(localized: reason.clientMessage).isEmpty)
        }
        #expect(String(localized: RevokeSessionReason.hostSleeping.clientMessage)
            .localizedCaseInsensitiveContains("sleep"))
        #expect(String(localized: RevokeSessionReason.peerRevoked.clientMessage)
            .localizedCaseInsensitiveContains("revoked"))

        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let host = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["127.0.0.1:47800"],
            pairedAtUnixSeconds: 1000,
            lastConnectedAtUnixSeconds: nil
        )
        _ = try await hostStore.saveHost(host)
        let transport = GatedOrderTransport()
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            transportFactory: { _ in transport },
            networkPathMonitor: nil
        )
        await store.loadPairedHosts()
        try await store.connect(to: host, preferredRoute: .localNetwork(host: "127.0.0.1", port: 47800))
        try await waitUntilPowerCondition { store.connectionState.isConnected }

        try await transport.enqueueInbound(WireFrame(
            channel: .control,
            payload: ControlMessage.revokeSession(reason: .hostSleeping).encode()
        ))
        try await waitUntilPowerCondition { store.connectionState == .disconnected }
        #expect(store.lastErrorMessage == RevokeSessionReason.hostSleeping.clientMessage)
        #expect(store.failoverStatus == .idle)
    }

    @Test("Session end clears power notice and clearPowerActionNotice clears notice")
    func sessionEndAndClearPowerNoticeResetNotice() async throws {
        let probeCount = Mutex(0)
        let (store, transport) = try await connectFailoverProbeStore {
            probeCount.withLock { $0 += 1 }
        }
        let lockID = try #require(await store.requestLockMac())
        try await transport.enqueueInbound(WireFrame(
            channel: .control,
            payload: ControlMessage.powerActionResult(
                PowerActionResult(requestID: lockID, action: .lock, status: .done)
            ).encode()
        ))
        try await waitUntilPowerCondition { store.lastPowerActionNotice == "Mac locked." }
        store.clearPowerActionNotice()
        #expect(store.lastPowerActionNotice == nil)

        let secondLockID = try #require(await store.requestLockMac())
        try await transport.enqueueInbound(WireFrame(
            channel: .control,
            payload: ControlMessage.powerActionResult(
                PowerActionResult(requestID: secondLockID, action: .lock, status: .done)
            ).encode()
        ))
        try await waitUntilPowerCondition { store.lastPowerActionNotice == "Mac locked." }

        await store.disconnect(reason: "session ended")
        #expect(store.lastPowerActionNotice == nil)
    }

    private func waitUntilPowerCondition(
        timeout: Duration = .seconds(2),
        _ predicate: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(predicate())
    }
}

private extension GatedOrderTransport {
    func enqueueSleepResultAndDrop(_ result: PowerActionResult) throws {
        try enqueueInbound(WireFrame(channel: .control, payload: ControlMessage.ping(timestampMs: 1).encode()))
        try enqueueInbound(WireFrame(channel: .control, payload: ControlMessage.powerActionResult(result).encode()))
        simulateTransportDrop()
    }
}
