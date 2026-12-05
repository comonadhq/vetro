import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

actor NodeIDWriteGatedStore: PeerStore {
    private let records: InMemoryPeerStore
    private var isHoldArmed = true
    private var holdEntryWaiter: CheckedContinuation<Void, Never>?
    private var heldWrite: CheckedContinuation<Void, Never>?
    private var writeFinishWaiter: CheckedContinuation<Void, Never>?
    private var failsNextRevoke = false

    init(records: InMemoryPeerStore) {
        self.records = records
    }

    func waitUntilNodeIDWriteHeld() async {
        guard heldWrite == nil else {
            return
        }
        await withCheckedContinuation { holdEntryWaiter = $0 }
    }

    func releaseNodeIDWriteAndWaitUntilFinished() async {
        await withCheckedContinuation { continuation in
            writeFinishWaiter = continuation
            heldWrite?.resume()
            heldWrite = nil
        }
    }

    func failNextRevoke() {
        failsNextRevoke = true
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        try await records.loadPeers()
    }

    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        if peer.tailnetNodeID != nil {
            await holdNodeIDWrite()
        }
        defer { finishNodeIDWrite() }
        try await records.savePeer(peer)
    }

    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        await holdNodeIDWrite()
        defer { finishNodeIDWrite() }
        try await records.updateTailnetNodeID(nodeID, ofPeerWith: publicKey)
    }

    func clearTailnetNodeIDs() async throws(NetworkAdapterError) {
        try await records.clearTailnetNodeIDs()
    }

    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        guard !failsNextRevoke else {
            failsNextRevoke = false
            throw .peerPersistenceFailed("revoke failed")
        }
        try await records.revokePeer(publicKey: publicKey)
    }

    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        try await records.containsPeer(publicKey: publicKey)
    }

    private func holdNodeIDWrite() async {
        guard isHoldArmed else {
            return
        }
        isHoldArmed = false
        await withCheckedContinuation { continuation in
            heldWrite = continuation
            holdEntryWaiter?.resume()
            holdEntryWaiter = nil
        }
    }

    private func finishNodeIDWrite() {
        writeFinishWaiter?.resume()
        writeFinishWaiter = nil
    }
}
