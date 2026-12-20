import CryptoNoise
import Foundation
import NetworkAdapters
import Synchronization
import Testing
import TransportCore
@testable import VetroHost

private final class FakeKeychainBackend: KeychainRecordBackend, Sendable {
    private struct State {
        var entries: [String: Data] = [:]
        var shouldFailWrites = false
    }

    private let state = Mutex(State())

    func setFailWrites(_ fail: Bool) {
        state.withLock { $0.shouldFailWrites = fail }
    }

    func readData(service: String, account: String) throws(NetworkAdapterError) -> Data? {
        state.withLock { $0.entries["\(service)::\(account)"] }
    }

    func writeData(
        _ data: Data,
        service: String,
        account: String,
        accessibleAfterFirstUnlock _: Bool
    ) throws(NetworkAdapterError) {
        let didFail = state.withLock { current -> Bool in
            if current.shouldFailWrites {
                return true
            }
            current.entries["\(service)::\(account)"] = data
            return false
        }
        if didFail {
            throw .peerPersistenceFailed("injected keychain write error")
        }
    }

    func deleteData(service: String, account: String) throws(NetworkAdapterError) {
        state.withLock { _ = $0.entries.removeValue(forKey: "\(service)::\(account)") }
    }
}

@Suite("KeychainPeerStore Persistence and Rollback")
struct KeychainPeerStoreTests {
    @Test("persistPeer saves, loads, and revokes paired clients without touching system Keychain")
    func persistLoadAndRevokePeer() async throws {
        let backend = FakeKeychainBackend()
        let store = KeychainPeerStore(backend: backend)
        let key = NoisePrivateKey().publicKey
        let peer = PairedPeer(id: "iphone-1", name: "Alex iPhone", publicKey: key, pairedAtUnixSeconds: 1700)

        try await store.persistPeer(peer)
        let loaded = try await store.loadPeers()
        #expect(loaded == [peer])
        #expect(try await store.containsPeer(publicKey: key) == true)

        try await store.revokePeer(publicKey: key)
        #expect(try await store.loadPeers().isEmpty)
        #expect(try await store.containsPeer(publicKey: key) == false)
    }

    @Test("Failed Keychain write aborts persistPeer leaving zero saved peers [control:keychain-save-rollback]")
    func failedKeychainWriteLeavesZeroPeers() async throws {
        let backend = FakeKeychainBackend()
        backend.setFailWrites(true)
        let store = KeychainPeerStore(backend: backend)
        let key = NoisePrivateKey().publicKey
        let peer = PairedPeer(id: "iphone-1", name: "Alex iPhone", publicKey: key, pairedAtUnixSeconds: 1700)

        await #expect(throws: NetworkAdapterError.peerPersistenceFailed("injected keychain write error")) {
            try await store.persistPeer(peer)
        }
        #expect(try await store.loadPeers().isEmpty)
        #expect(try await store.containsPeer(publicKey: key) == false)
    }

    @Test("A node ID update sets it on a saved Pairing and writes nothing back for a revoked Client")
    func nodeIDUpdateChangesOnlyASavedPairing() async throws {
        let store = KeychainPeerStore(backend: FakeKeychainBackend())
        let savedKey = NoisePrivateKey().publicKey
        let revokedKey = NoisePrivateKey().publicKey
        let nodeID = try TailnetStableNodeID(validating: "CLIENTNODE2")
        try await store.persistPeer(
            PairedPeer(id: "iphone-1", name: "Alex iPhone", publicKey: savedKey, pairedAtUnixSeconds: 1700)
        )
        try await store.persistPeer(
            PairedPeer(id: "ipad-1", name: "Alex iPad", publicKey: revokedKey, pairedAtUnixSeconds: 1701)
        )
        try await store.revokePeer(publicKey: revokedKey)

        try await store.updateTailnetNodeID(nodeID, ofPeerWith: savedKey)
        try await store.updateTailnetNodeID(nodeID, ofPeerWith: revokedKey)

        #expect(try await store.loadPeers() == [
            PairedPeer(
                id: "iphone-1",
                name: "Alex iPhone",
                publicKey: savedKey,
                pairedAtUnixSeconds: 1700,
                tailnetNodeID: nodeID
            )
        ])
    }

    @Test(
        "SystemKeychainRecordBackend saves, reloads, and revokes a peer on ad-hoc Host builds",
        .enabled(
            if: ProcessInfo.processInfo.environment[
                SystemKeychainRecordBackend.allowUnderTestsEnvironmentKey
            ] == "1"
        )
    )
    func systemKeychainBackendSavesReloadsAndRevokes() async throws {
        let uniqueService = "uk.co.comonad.vetro.tests.\(UUID().uuidString)"
        let store = KeychainPeerStore(backend: SystemKeychainRecordBackend(), service: uniqueService)
        let key = NoisePrivateKey().publicKey
        let peer = PairedPeer(id: "sys-1", name: "System Test iPhone", publicKey: key, pairedAtUnixSeconds: 1800)

        try await store.persistPeer(peer)
        let reloadedStore = KeychainPeerStore(backend: SystemKeychainRecordBackend(), service: uniqueService)
        let loaded = try await reloadedStore.loadPeers()
        #expect(loaded == [peer])

        try await reloadedStore.revokePeer(publicKey: key)
        #expect(try await reloadedStore.loadPeers().isEmpty)
    }

    @Test("HostRevokeMarks persists marks across instances and HostSessionController applies them on start")
    @MainActor
    func hostRevokeMarksPersistAndApplyBeforeHostingAcceptsConnections() async throws {
        let backend = FakeKeychainBackend()
        let peerStore = KeychainPeerStore(backend: backend)
        let firstMarks = HostRevokeMarks(backend: backend)
        let revokedKey = NoisePrivateKey().publicKey
        let keptKey = NoisePrivateKey().publicKey

        try await peerStore.savePeer(
            PairedPeer(id: "rev-1", name: "Revoked iPhone", publicKey: revokedKey, pairedAtUnixSeconds: 100)
        )
        try await peerStore.savePeer(
            PairedPeer(id: "kept-1", name: "Kept iPad", publicKey: keptKey, pairedAtUnixSeconds: 200)
        )
        try await firstMarks.saveMark(for: revokedKey)

        let freshMarks = HostRevokeMarks(backend: backend)
        #expect(try await freshMarks.loadMarks() == [revokedKey])

        let controller = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: peerStore,
            revokeMarkStore: freshMarks,
            tailnetSettings: makePrivateHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        #expect(controller.pairedPeers.map(\.publicKeyHex) == [keptKey.hexString])
        #expect(try await peerStore.containsPeer(publicKey: revokedKey) == false)
        #expect(try await HostRevokeMarks(backend: backend).loadMarks().isEmpty)
    }

    @Test("HostSessionController default revoke store reuses KeychainPeerStore backend when revokeMarkStore is nil")
    @MainActor
    func defaultRevokeMarkStoreReusesInjectedBackend() async throws {
        let backend = FakeKeychainBackend()
        let peerStore = KeychainPeerStore(backend: backend)
        let pendingMarks = HostRevokeMarks(backend: backend)
        let revokedKey = NoisePrivateKey().publicKey
        let keptKey = NoisePrivateKey().publicKey

        try await peerStore.savePeer(
            PairedPeer(id: "rev-nil", name: "Revoked iPhone", publicKey: revokedKey, pairedAtUnixSeconds: 100)
        )
        try await peerStore.savePeer(
            PairedPeer(id: "kept-nil", name: "Kept iPad", publicKey: keptKey, pairedAtUnixSeconds: 200)
        )
        try await pendingMarks.saveMark(for: revokedKey)

        let controller = HostSessionController(
            hostStaticKey: NoisePrivateKey(),
            enableBonjour: false,
            peerStore: peerStore,
            revokeMarkStore: nil,
            tailnetSettings: makePrivateHostTailnetSettings()
        )
        try await controller.startHosting(port: 0)
        defer { Task { await controller.stopHosting() } }

        #expect(controller.pairedPeers.map(\.publicKeyHex) == [keptKey.hexString])
        #expect(try await peerStore.containsPeer(publicKey: revokedKey) == false)
        #expect(try await HostRevokeMarks(backend: backend).loadMarks().isEmpty)
    }
}
