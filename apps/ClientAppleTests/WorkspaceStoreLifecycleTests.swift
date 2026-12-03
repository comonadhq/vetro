import CoreProtocol
import CryptoNoise
import Foundation
import Synchronization
import Testing
@testable import VetroClient

@MainActor
@Suite("WorkspaceStore Connection Lifecycle and Removal Safety", .timeLimit(.minutes(1)))
struct WorkspaceStoreLifecycleTests {
    @Test("Cancelled connect unwinding does not clear a newer connection's operation state")
    func unwindingCancelledConnectDoesNotResetNewerOperationState() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let firstTransport = GatedPairingTransport(pairError: nil, pauseConnect: true, pauseWelcome: true)
        let secondTransport = GatedPairingTransport(pairError: nil, pauseConnect: true, pauseWelcome: true)
        let thirdTransport = GatedPairingTransport(pairError: nil, pauseConnect: false, pauseWelcome: true)
        let transports = [firstTransport, secondTransport, thirdTransport]
        let nextIndex = Mutex(0)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false,
            transportFactory: { _ in
                let index = nextIndex.withLock { current in
                    let selected = min(current, transports.count - 1)
                    current += 1
                    return selected
                }
                return transports[index]
            }
        )
        let firstHost = PairedHostRecord(
            hostName: "First Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        let secondHost = PairedHostRecord(
            hostName: "Second Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54322"],
            pairedAtUnixSeconds: 200,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(firstHost)
        try await hostStore.saveHost(secondHost)
        await store.loadPairedHosts()

        let firstConnect = Task { @MainActor in
            try? await store.connect(to: firstHost)
        }
        await firstTransport.waitUntilPairingPaused()

        await store.removeHost(firstHost)
        #expect(store.operationState == .idle)

        let secondConnect = Task { @MainActor in
            try? await store.connect(to: secondHost)
        }
        await secondTransport.waitUntilPairingPaused()
        #expect(store.operationState == .connecting)

        await firstTransport.resumePairing()
        await firstConnect.value

        #expect(store.operationState == .connecting)
        await #expect(throws: ClientPairingError.self) {
            try await store.connect(to: secondHost)
        }

        await store.disconnect(reason: "test cleanup")
        await secondTransport.resumePairing()
        await secondConnect.value
    }

    @Test("removeHost disconnects pending session and clears in-memory record even when Keychain reload fails")
    func removeHostDisconnectsAndClearsInMemoryPairingWhenReloadFails() async throws {
        let keychain = ReloadFailingKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let transport = GatedPairingTransport(pairError: nil, pauseConnect: false, pauseWelcome: true)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false,
            transportFactory: { _ in transport }
        )
        let record = PairedHostRecord(
            hostName: "Studio Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(record)
        await store.loadPairedHosts()
        try await store.connect(to: record)
        #expect(store.connectionState == .connecting(hostName: "Studio Mac"))

        keychain.failReadsAfterNextWrite()
        await store.removeHost(record)

        #expect(store.pairedHosts.isEmpty)
        #expect(store.connectionState == .disconnected)
        #expect(store.activeTransport == nil)
        #expect(store.activeConnectedHostPublicKeyHex == nil)
        #expect(store.operationState == .idle)
        #expect(await transport.closed)
        #expect(store.isEffectiveInputEnabled == false)
        #expect(store.lastErrorMessage?.contains("simulated keychain reload error") == true)
    }

    @Test("Old transport drop while draining disconnect does not abort a new Mac connection")
    func oldTransportDropWhileDrainingDisconnectDoesNotAbortNewConnect() async throws {
        let keychain = InMemoryClientKeychainBackend()
        let hostStore = PairedHostStore(backend: keychain)
        let firstTransport = GatedOrderTransport(pauseFirstInput: true)
        let secondTransport = GatedOrderTransport(pauseFirstInput: false)
        let transports = [firstTransport, secondTransport]
        let nextIndex = Mutex(0)
        let store = WorkspaceStore(
            hostStore: hostStore,
            identityStore: ClientIdentityStore(backend: keychain),
            enableBonjour: false,
            transportFactory: { _ in
                let index = nextIndex.withLock { current in
                    let selected = min(current, transports.count - 1)
                    current += 1
                    return selected
                }
                return transports[index]
            }
        )
        let firstHost = PairedHostRecord(
            hostName: "First Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54321"],
            pairedAtUnixSeconds: 100,
            lastConnectedAtUnixSeconds: nil
        )
        let secondHost = PairedHostRecord(
            hostName: "Second Mac",
            publicKeyHex: NoisePrivateKey().publicKey.hexString,
            endpoints: ["lan://127.0.0.1:54322"],
            pairedAtUnixSeconds: 200,
            lastConnectedAtUnixSeconds: nil
        )
        try await hostStore.saveHost(firstHost)
        try await hostStore.saveHost(secondHost)
        await store.loadPairedHosts()

        try await store.connect(to: firstHost)
        try await waitUntilMainActor { store.readyInputSurfaceRevision != nil }

        _ = store.enqueuePhysicalKeyDown(hidUsageCode: 0x04, modifiers: [])
        await firstTransport.waitUntilFirstInputPaused()

        let disconnectTask = Task { @MainActor in
            await store.disconnect(reason: "user tapped done")
        }
        try await waitUntilMainActor { store.connectionState == .disconnected }

        let secondConnect = Task { @MainActor in
            try? await store.connect(to: secondHost)
        }
        try await waitUntilMainActor { store.operationState == .connecting }

        await firstTransport.simulateTransportDrop()
        await disconnectTask.value
        await secondConnect.value

        #expect(await firstTransport.closed)
        try await waitUntilMainActor { store.connectionState.isConnected }
        #expect(store.activeConnectedHostPublicKeyHex == secondHost.publicKeyHex)
        #expect(store.operationState == .idle)
        await store.disconnect(reason: "test cleanup")
    }

    @Test("LoopbackLANHostFixture releases fixture and server after stop without retain cycles")
    func loopbackLANHostFixtureDeallocatesAfterStop() async throws {
        weak var weakFixture: LoopbackLANHostFixture?
        weak var weakServer: AnyObject?
        do {
            let fixture = try await LoopbackLANHostFixture.start(hostName: "Dealloc Check")
            weakFixture = fixture
            weakServer = fixture.server
            await fixture.server.stop()
        }
        #expect(weakFixture == nil)
        #expect(weakServer == nil)
    }

    private func waitUntilMainActor(
        timeout: Duration = .seconds(3),
        condition: @MainActor () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                Issue.record("Timed out waiting for lifecycle condition")
                throw ProtocolError.invalidState(expected: "condition true", actual: "timeout")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

private final class ReloadFailingKeychainBackend: ClientKeychainBackend, Sendable {
    private struct State {
        var armOnNextWrite = false
        var shouldFailReads = false
    }

    private let inner = InMemoryClientKeychainBackend()
    private let state = Mutex(State())

    func failReadsAfterNextWrite() {
        state.withLock { $0.armOnNextWrite = true }
    }

    func readData(service: String, account: String) throws(ClientKeychainError) -> Data? {
        let fail = state.withLock { $0.shouldFailReads }
        if fail {
            throw .readFailed("simulated keychain reload error")
        }
        return try inner.readData(service: service, account: account)
    }

    func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError) {
        try inner.writeData(data, service: service, account: account)
        state.withLock { current in
            if current.armOnNextWrite {
                current.armOnNextWrite = false
                current.shouldFailReads = true
            }
        }
    }

    func deleteData(service: String, account: String) throws(ClientKeychainError) {
        try inner.deleteData(service: service, account: account)
        state.withLock { current in
            if current.armOnNextWrite {
                current.armOnNextWrite = false
                current.shouldFailReads = true
            }
        }
    }
}
