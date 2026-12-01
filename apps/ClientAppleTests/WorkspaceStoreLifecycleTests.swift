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
}
