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

    private func makeStore(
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

    private func makeHost(_ name: String, endpoints: [String]) -> PairedHostRecord {
        PairedHostRecord(
            hostName: name,
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: endpoints,
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
    }

    private func runBounded(timeout: Duration, operation: @escaping @MainActor () async -> Void) async -> Bool {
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

    private func waitUntilMainActor(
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
