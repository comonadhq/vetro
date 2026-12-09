import CoreProtocol
import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroClient

@MainActor
@Suite("WorkspaceStore Connect Hardening", .serialized, .timeLimit(.minutes(1)))
struct WorkspaceStoreConnectHardeningTests {
    @Test("Cancel and route replacement do not wait on a stalled Hello write")
    func cancelAndReplacementDoNotWaitOnStalledHelloWrite() async throws {
        let firstTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", pauseSendUntilClose: true)
        let secondTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", pauseSendUntilClose: true)
        let thirdTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", priorTransport: secondTransport)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let store = makeStore(
            keychain: keychain,
            hostStore: hostStore,
            transports: [firstTransport, secondTransport, thirdTransport]
        )
        await store.refreshEntitlement()
        let host = makeHost("Studio Mac", endpoints: ["lan://127.0.0.1:54321", "cf://studio.example.com"])
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        let lanRoute = TransportRoute.localNetwork(host: "127.0.0.1", port: 54321)
        let firstConnect = Task { @MainActor in
            try? await store.connect(to: host, preferredRoute: lanRoute)
        }
        await firstTransport.waitUntilSendPaused()

        let cancelFinished = await runBounded(timeout: .seconds(1)) {
            await store.disconnect(reason: "cancel stalled hello")
        }
        #expect(cancelFinished)
        if !cancelFinished {
            await firstTransport.close()
        }
        await firstConnect.value
        #expect(await firstTransport.closeCompleted)
        #expect(store.operationState == .idle)
        #expect(store.connectionState == .disconnected)

        let secondConnect = Task { @MainActor in
            try? await store.connect(to: host, preferredRoute: lanRoute)
        }
        await secondTransport.waitUntilSendPaused()

        let cfRoute = TransportRoute.cloudflareNamedTunnel(hostname: "studio.example.com")
        let replaceFinished = await runBounded(timeout: .seconds(1)) {
            try? await store.connect(to: host, preferredRoute: cfRoute, replacePendingConnect: true)
        }
        #expect(replaceFinished)
        if !replaceFinished {
            await secondTransport.close()
        }
        await secondConnect.value
        try await waitUntilMainActor { store.connectionState.isConnected }
        #expect(await secondTransport.closeCompleted)
        #expect(await thirdTransport.connectCallCount == 1)
        #expect(await thirdTransport.startedBeforePriorCloseCompleted == false)
        #expect(store.activeTransportRoute == cfRoute)
        await store.disconnect(reason: "test cleanup")
    }

    @Test("Pending connect attempt stays visible during teardown wait and Cancel targets only its token")
    func pendingConnectAttemptStaysVisibleDuringTeardownAndCancelsByToken() async throws {
        let closeGate = LifecycleGate()
        let firstTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", closeGate: closeGate)
        let secondTransport = try GatedCloseSessionTransport(hostName: "Studio Mac", priorTransport: firstTransport)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let store = makeStore(keychain: keychain, hostStore: hostStore, transports: [firstTransport, secondTransport])
        await store.refreshEntitlement()
        let host = makeHost("Studio Mac", endpoints: ["lan://127.0.0.1:54321", "cf://studio.example.com"])
        try await hostStore.saveHost(host)
        await store.loadPairedHosts()

        try await store.connect(to: host, preferredRoute: .localNetwork(host: "127.0.0.1", port: 54321))
        try await waitUntilMainActor { store.connectionState.isConnected }

        let disconnectTask = Task { @MainActor in
            await store.disconnect(reason: "cancel")
        }
        await closeGate.waitUntilEntered()

        let cfRoute = TransportRoute.cloudflareNamedTunnel(hostname: "studio.example.com")
        let retryTask = Task { @MainActor in
            try? await store.connect(to: host, preferredRoute: cfRoute, replacePendingConnect: true)
        }
        try await waitUntilMainActor { store.pendingConnectAttempt != nil }
        let attempt = try #require(store.pendingConnectAttempt)
        #expect(attempt.hostName == "Studio Mac")
        #expect(store.connectionState == .disconnected)

        await store.cancelPendingConnect(token: UUID())
        #expect(store.pendingConnectAttempt == attempt)
        #expect(store.operationState == .connecting)

        await store.cancelPendingConnect(token: attempt.token)
        #expect(store.pendingConnectAttempt == nil)
        #expect(store.operationState == .idle)

        await closeGate.release()
        await disconnectTask.value
        await retryTask.value
        #expect(await secondTransport.connectCallCount == 0)
        #expect(store.pendingConnectAttempt == nil)
        #expect(store.connectionState == .disconnected)
    }

    @Test("Cancelled Connection Check caller does not hijack a live check and propagates cancellation")
    func cancelledConnectionCheckCallerDoesNotHijackAndPropagatesCancellation() async throws {
        let probeGate = LifecycleGate()
        let probeCount = Mutex(0)
        let probeObservedCancel = Mutex(false)
        let keychain = InMemoryClientKeychainBackend()
        let store = WorkspaceStore(
            hostStore: PairedHostStore(backend: keychain),
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: StoreKitEntitlementAdapter(entitlementMode: .selfBuilt),
            enableBonjour: false,
            dualWSSCheckProber: { _, _, _, _ throws(NetworkAdapterError) in
                let call = probeCount.withLock { current -> Int in
                    current += 1
                    return current
                }
                if call == 1 {
                    await probeGate.enterAndWait()
                    return 25
                }
                if call == 2 {
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(5))
                    }
                    probeObservedCancel.withLock { $0 = true }
                    throw .connectionClosed
                }
                return 99
            },
            networkPathMonitor: nil
        )
        await store.refreshEntitlement()
        let host = makeHost("Studio Mac", endpoints: ["cf://studio.example.com"])
        var assignedGeneration: UInt64?
        let activeCheck = Task { @MainActor in
            await store.runConnectionCheck(for: host) { assignedGeneration = $0 }
        }
        await probeGate.waitUntilEntered()
        let liveGeneration = try #require(assignedGeneration)
        store.cancelConnectionCheck(generation: liveGeneration - 1, forHostPublicKeyHex: host.publicKeyHex)

        let cancelledCaller = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            await store.runConnectionCheck(for: host)
        }
        await cancelledCaller.value
        await probeGate.release()
        await activeCheck.value

        #expect(probeCount.withLock { $0 } == 1)
        #expect(store.diagnosticResults.first?.status == .reachable(latencyMs: 25))

        let cancellableCheck = Task { @MainActor in
            await store.runConnectionCheck(for: host)
        }
        try await waitUntilMainActor { probeCount.withLock { $0 } == 2 }
        cancellableCheck.cancel()
        await cancellableCheck.value
        #expect(probeObservedCancel.withLock { $0 } == true)
    }

    @Test("Cellular preflight rejects Free target with only Cloudflare candidates before disconnecting active session")
    func cellularPreflightRejectsFreeCloudflareTargetBeforeDisconnectingActiveSession() async throws {
        let firstTransport = try GatedCloseSessionTransport(hostName: "Host A")
        let secondTransport = try GatedCloseSessionTransport(hostName: "Host B")
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let freeAdapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: CountingStoreKitClient()
        )
        let store = makeStore(
            keychain: keychain,
            hostStore: hostStore,
            transports: [firstTransport, secondTransport],
            entitlementAdapter: freeAdapter
        )
        await store.refreshEntitlement()
        let hostA = makeHost("Host A", endpoints: ["lan://127.0.0.1:54321"])
        let hostB = makeHost("Host B", endpoints: ["lan://192.168.1.20:54321", "cf://host-b.example.com"])
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        await store.loadPairedHosts()

        try await store.connect(to: hostA)
        try await waitUntilMainActor { store.connectionState.isConnected }

        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)
        store.setDiscoveredHostsForTesting([
            DiscoveredLocalHost(
                serviceName: "Host B",
                domain: "local.",
                hostPublicKeyFingerprint: String(hostB.publicKeyHex.prefix(16)),
                port: 54321,
                endpoint: .hostPort(host: "192.168.1.20", port: 54321)
            )
        ])

        await #expect(throws: ClientPairingError.routeNeedsPersonal(.cloudflareTunnel)) {
            try await store.connect(to: hostB)
        }
        #expect(await firstTransport.closeCompleted == false)
        #expect(await secondTransport.connectCallCount == 0)
        #expect(store.connectionState.isConnected)
        #expect(store.activeConnectedHostPublicKeyHex == hostA.publicKeyHex)
        #expect(store.upgradePromptReason == .cloudflareTunnel)
        await store.disconnect(reason: "test cleanup")
    }

    @Test("Path change to cellular during teardown keeps the preflight route selection snapshot")
    func pathChangeDuringTeardownKeepsPreflightRouteSelectionSnapshot() async throws {
        let closeGate = LifecycleGate()
        let firstTransport = try GatedCloseSessionTransport(hostName: "Host A", closeGate: closeGate)
        let secondTransport = try GatedCloseSessionTransport(hostName: "Host B", priorTransport: firstTransport)
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let freeAdapter = StoreKitEntitlementAdapter(
            entitlementMode: .storeKitManaged,
            billingClient: CountingStoreKitClient()
        )
        let store = makeStore(
            keychain: keychain,
            hostStore: hostStore,
            transports: [firstTransport, secondTransport],
            entitlementAdapter: freeAdapter
        )
        await store.refreshEntitlement()
        let hostA = makeHost("Host A", endpoints: ["lan://127.0.0.1:54321"])
        let hostB = makeHost("Host B", endpoints: ["lan://192.168.1.20:54321", "cf://host-b.example.com"])
        try await hostStore.saveHost(hostA)
        try await hostStore.saveHost(hostB)
        await store.loadPairedHosts()

        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .wifi)
        try await store.connect(to: hostA)
        try await waitUntilMainActor { store.connectionState.isConnected }

        let switchTask = Task { @MainActor in
            try await store.connect(to: hostB)
        }
        await closeGate.waitUntilEntered()
        store.lastNetworkPathSnapshot = NetworkPathSnapshot(isSatisfied: true, kind: .cellular)
        await closeGate.release()

        try await switchTask.value
        try await waitUntilMainActor { store.connectionState.isConnected }
        #expect(store.activeConnectedHostPublicKeyHex == hostB.publicKeyHex)
        #expect(store.activeTransportRoute == .localNetwork(host: "192.168.1.20", port: 54321))
        #expect(store.upgradePromptReason == nil)
        await store.disconnect(reason: "test cleanup")
    }
}

private extension WorkspaceStoreConnectHardeningTests {
    func makeStore(
        keychain: InMemoryClientKeychainBackend,
        hostStore: PairedHostStore,
        transports: [any ClientTransportSession],
        entitlementAdapter: StoreKitEntitlementAdapter = StoreKitEntitlementAdapter(entitlementMode: .selfBuilt)
    ) -> WorkspaceStore {
        let nextIndex = Mutex(0)
        return WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            groupStore: DeviceGroupStore(backend: keychain),
            entitlementAdapter: entitlementAdapter,
            enableBonjour: false,
            transportFactory: { _ in
                let index = nextIndex.withLock { current -> Int in
                    let selected = min(current, transports.count - 1)
                    current += 1
                    return selected
                }
                return transports[index]
            },
            networkPathMonitor: nil
        )
    }

    func makeHost(_ name: String, endpoints: [String]) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
    }

    func runBounded(timeout: Duration, operation: @escaping @MainActor () async -> Void) async -> Bool {
        let opTask = Task { @MainActor in
            await operation()
        }
        let deadline = ContinuousClock.now + timeout
        let completed = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                await opTask.value
                return true
            }
            group.addTask {
                let remaining = deadline - ContinuousClock.now
                if remaining > .zero {
                    try? await Task.sleep(for: remaining)
                }
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if !completed {
            opTask.cancel()
        }
        return completed
    }

    func waitUntilMainActor(
        timeout: Duration = .seconds(3),
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for condition")
                throw ProtocolError.invalidState(expected: "condition true", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}
