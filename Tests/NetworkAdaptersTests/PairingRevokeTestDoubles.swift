import CryptoNoise
import Foundation
import TransportCore
@testable import NetworkAdapters

actor AsyncSignal {
    private var signaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        guard !signaled else {
            return
        }
        signaled = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }

    func wait() async {
        guard !signaled else {
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }
}

actor DurableTestPeerBacking {
    private var peersByKeyHex: [String: PairedPeer] = [:]

    init(initialPeers: [PairedPeer] = []) {
        for peer in initialPeers {
            peersByKeyHex[peer.publicKeyHex] = peer
        }
    }

    func loadPeers() -> [PairedPeer] {
        peersByKeyHex.values.sorted { $0.pairedAtUnixSeconds < $1.pairedAtUnixSeconds }
    }

    func savePeer(_ peer: PairedPeer) {
        peersByKeyHex[peer.publicKeyHex] = peer
    }

    func updateTailnetNodeID(_ nodeID: TailnetStableNodeID, ofPeerWith publicKey: NoisePublicKey) {
        peersByKeyHex[publicKey.hexString]?.tailnetNodeID = nodeID
    }

    func clearTailnetNodeIDs() {
        peersByKeyHex = peersByKeyHex.mapValues(\.withoutTailnetNodeID)
    }

    func revokePeer(publicKey: NoisePublicKey) {
        peersByKeyHex.removeValue(forKey: publicKey.hexString)
    }

    func containsPeer(publicKey: NoisePublicKey) -> Bool {
        peersByKeyHex[publicKey.hexString] != nil
    }
}

actor StoppablePeerStore: PeerStore {
    enum Trap: Sendable {
        case none
        case holdBeforeSavePeer
        case stopAfterSavePeerWrite
        case stopBeforeRevokeDelete
        case failRevokeDelete
        case stopAfterRevokeDelete
    }

    private let backing: DurableTestPeerBacking
    private var trap: Trap = .none
    private var isStopped = false
    private var trapEntered = false
    private var trapEnteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    private var hasReleased = false

    init(backing: DurableTestPeerBacking) {
        self.backing = backing
    }

    func setTrap(_ trap: Trap) {
        self.trap = trap
        trapEntered = false
        hasReleased = false
    }

    func waitUntilTrapEntered() async {
        guard !trapEntered else {
            return
        }
        await withCheckedContinuation { trapEnteredWaiter = $0 }
    }

    func armNextTrapAndRelease(_ nextTrap: Trap) {
        trap = nextTrap
        trapEntered = false
        hasReleased = false
        if let waiter = releaseWaiter {
            releaseWaiter = nil
            waiter.resume()
        }
    }

    func simulateHostStop() {
        isStopped = true
        hasReleased = true
        if let waiter = releaseWaiter {
            releaseWaiter = nil
            waiter.resume()
        }
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        await backing.loadPeers()
    }

    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        if trap == .holdBeforeSavePeer {
            trap = .none
            await pauseAtTrap()
        }
        guard !isStopped else { throw .connectionClosed }
        await backing.savePeer(peer)
        if trap == .stopAfterSavePeerWrite {
            trap = .none
            await pauseAtTrap()
            if isStopped {
                throw .connectionClosed
            }
        }
    }

    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        guard !isStopped else { throw .connectionClosed }
        await backing.updateTailnetNodeID(nodeID, ofPeerWith: publicKey)
    }

    func clearTailnetNodeIDs() async throws(NetworkAdapterError) {
        guard !isStopped else { throw .connectionClosed }
        await backing.clearTailnetNodeIDs()
    }

    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        if trap == .stopBeforeRevokeDelete {
            trap = .none
            await pauseAtTrap()
        }
        if trap == .failRevokeDelete {
            trap = .none
            throw .peerPersistenceFailed("delete peer")
        }
        guard !isStopped else { throw .connectionClosed }
        await backing.revokePeer(publicKey: publicKey)
        if trap == .stopAfterRevokeDelete {
            trap = .none
            await pauseAtTrap()
            if isStopped {
                throw .connectionClosed
            }
        }
    }

    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        await backing.containsPeer(publicKey: publicKey)
    }

    private func pauseAtTrap() async {
        trapEntered = true
        if let waiter = trapEnteredWaiter {
            trapEnteredWaiter = nil
            waiter.resume()
        }
        guard !hasReleased else { return }
        await withCheckedContinuation { releaseWaiter = $0 }
    }
}

actor StoppableRevokeMarkStore: RevokeMarkStore {
    enum Operation: Equatable {
        case save(NoisePublicKey)
        case load
        case clear(NoisePublicKey)
    }

    private(set) var operations: [Operation] = []
    private let underlying: FileRevokeMarkStore
    private var isStopped = false
    private var saveMarkError: NetworkAdapterError?
    private var clearMarkError: NetworkAdapterError?
    private var trapOnSave = false
    private var trapOnLoad = false
    private var saveEntered = false
    private var loadEntered = false
    private var saveEnteredWaiter: CheckedContinuation<Void, Never>?
    private var loadEnteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    private var loadReleaseWaiter: CheckedContinuation<Void, Never>?
    private var hasReleased = false
    private var hasReleasedLoad = false

    init(fileURL: URL) {
        underlying = FileRevokeMarkStore(fileURL: fileURL)
    }

    func armTrapOnLoadMarks() {
        trapOnLoad = true
        loadEntered = false
        hasReleasedLoad = false
    }

    func waitUntilLoadMarksTrapped() async {
        guard !loadEntered else { return }
        await withCheckedContinuation { loadEnteredWaiter = $0 }
    }

    func releaseLoadMarksTrap() {
        hasReleasedLoad = true
        if let waiter = loadReleaseWaiter {
            loadReleaseWaiter = nil
            waiter.resume()
        }
    }

    func armTrapAfterSaveMark() {
        trapOnSave = true
        saveEntered = false
        hasReleased = false
    }

    func waitUntilSaveMarkTrapped() async {
        guard !saveEntered else { return }
        await withCheckedContinuation { saveEnteredWaiter = $0 }
    }

    func simulateHostStop() {
        isStopped = true
        hasReleased = true
        if let waiter = releaseWaiter {
            releaseWaiter = nil
            waiter.resume()
        }
    }

    func loadMarks() async throws(NetworkAdapterError) -> [NoisePublicKey] {
        operations.append(.load)
        if trapOnLoad {
            trapOnLoad = false
            loadEntered = true
            if let waiter = loadEnteredWaiter {
                loadEnteredWaiter = nil
                waiter.resume()
            }
            if !hasReleasedLoad {
                await withCheckedContinuation { loadReleaseWaiter = $0 }
            }
        }
        return try await underlying.loadMarks()
    }

    func setSaveMarkError(_ error: NetworkAdapterError?) {
        saveMarkError = error
    }

    func saveMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        operations.append(.save(publicKey))
        if let saveMarkError {
            throw saveMarkError
        }
        guard !isStopped else { throw .connectionClosed }
        try await underlying.saveMark(for: publicKey)
        if trapOnSave {
            trapOnSave = false
            saveEntered = true
            if let waiter = saveEnteredWaiter {
                saveEnteredWaiter = nil
                waiter.resume()
            }
            if !hasReleased {
                await withCheckedContinuation { releaseWaiter = $0 }
            }
            if isStopped {
                throw .connectionClosed
            }
        }
    }

    func setClearMarkError(_ error: NetworkAdapterError?) {
        clearMarkError = error
    }

    func clearMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        operations.append(.clear(publicKey))
        if let clearMarkError {
            throw clearMarkError
        }
        guard !isStopped else { throw .connectionClosed }
        try await underlying.clearMark(for: publicKey)
    }
}
