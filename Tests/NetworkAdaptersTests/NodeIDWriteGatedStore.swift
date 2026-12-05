import CryptoNoise
import Foundation
import NetworkAdapters
import TransportCore

actor NodeIDWriteGatedStore: PeerStore {
    enum HeldCall: Sendable {
        case nodeIDWrite
        case peerLoad
    }

    private let records: InMemoryPeerStore
    private let heldCall: HeldCall
    private var isHoldArmed = true
    private var holdEntryWaiter: CheckedContinuation<Void, Never>?
    private var heldContinuation: CheckedContinuation<Void, Never>?
    private var heldCallFinishWaiter: CheckedContinuation<Void, Never>?
    private var failsNextRevoke = false

    init(records: InMemoryPeerStore, holding heldCall: HeldCall = .nodeIDWrite) {
        self.records = records
        self.heldCall = heldCall
    }

    func waitUntilHeld() async {
        guard heldContinuation == nil else {
            return
        }
        await withCheckedContinuation { holdEntryWaiter = $0 }
    }

    func releaseAndWaitUntilFinished() async {
        await withCheckedContinuation { continuation in
            heldCallFinishWaiter = continuation
            heldContinuation?.resume()
            heldContinuation = nil
        }
    }

    func failNextRevoke() {
        failsNextRevoke = true
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        let wasHeld = await holdIfHeld(.peerLoad)
        defer { finishIfHeld(wasHeld) }
        return try await records.loadPeers()
    }

    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        let wasHeld = peer.tailnetNodeID != nil ? await holdIfHeld(.nodeIDWrite) : false
        defer { finishIfHeld(wasHeld) }
        try await records.savePeer(peer)
    }

    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        let wasHeld = await holdIfHeld(.nodeIDWrite)
        defer { finishIfHeld(wasHeld) }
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

    private func holdIfHeld(_ call: HeldCall) async -> Bool {
        guard isHoldArmed, call == heldCall else {
            return false
        }
        isHoldArmed = false
        await withCheckedContinuation { continuation in
            heldContinuation = continuation
            holdEntryWaiter?.resume()
            holdEntryWaiter = nil
        }
        return true
    }

    private func finishIfHeld(_ wasHeld: Bool) {
        guard wasHeld else {
            return
        }
        heldCallFinishWaiter?.resume()
        heldCallFinishWaiter = nil
    }
}
