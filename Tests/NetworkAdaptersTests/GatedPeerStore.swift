import CryptoNoise
import Foundation
import TransportCore
@testable import NetworkAdapters

actor GatedPeerStore: PeerStore {
    enum GateOperation {
        case loadPeers
        case containsPeer
        case savePeer
    }

    private var peersByKeyHex: [String: PairedPeer] = [:]
    private var armedGate: GateOperation?
    private var hasEnteredGate = false
    private var gateEnteredWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    private var hasReleasedGate = false
    private var hasEndedGatedSave = false
    private var gatedSaveEndWaiter: CheckedContinuation<Void, Never>?

    init(initialPeers: [PairedPeer] = []) {
        for peer in initialPeers {
            peersByKeyHex[peer.publicKeyHex] = peer
        }
    }

    func armGate(on operation: GateOperation) {
        armedGate = operation
        hasEnteredGate = false
        hasReleasedGate = false
        hasEndedGatedSave = false
    }

    func waitUntilGateEntered() async {
        guard !hasEnteredGate else {
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if hasEnteredGate || Task.isCancelled {
                    continuation.resume()
                } else {
                    gateEnteredWaiter = continuation
                }
            }
        } onCancel: {
            Task { await self.resumeGateEnteredWaiter() }
        }
    }

    private func resumeGateEnteredWaiter() {
        if let waiter = gateEnteredWaiter {
            gateEnteredWaiter = nil
            waiter.resume()
        }
    }

    func waitUntilGatedSaveEnds() async {
        guard !hasEndedGatedSave else {
            return
        }
        await withCheckedContinuation { gatedSaveEndWaiter = $0 }
    }

    func hasNoRecord(of publicKey: NoisePublicKey, within limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while peersByKeyHex[publicKey.hexString] != nil, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return peersByKeyHex[publicKey.hexString] == nil
    }

    func releaseGate() {
        hasReleasedGate = true
        if let waiter = releaseWaiter {
            releaseWaiter = nil
            waiter.resume()
        }
    }

    func loadPeers() async throws(NetworkAdapterError) -> [PairedPeer] {
        let snapshot = peersByKeyHex.values.sorted { $0.pairedAtUnixSeconds < $1.pairedAtUnixSeconds }
        await pauseIfArmed(.loadPeers)
        return snapshot
    }

    func savePeer(_ peer: PairedPeer) async throws(NetworkAdapterError) {
        let wasGated = await pauseIfArmed(.savePeer)
        peersByKeyHex[peer.publicKeyHex] = peer
        if wasGated {
            hasEndedGatedSave = true
            gatedSaveEndWaiter?.resume()
            gatedSaveEndWaiter = nil
        }
    }

    func updateTailnetNodeID(
        _ nodeID: TailnetStableNodeID,
        ofPeerWith publicKey: NoisePublicKey
    ) async throws(NetworkAdapterError) {
        peersByKeyHex[publicKey.hexString]?.tailnetNodeID = nodeID
    }

    func clearTailnetNodeIDs() async throws(NetworkAdapterError) {
        peersByKeyHex = peersByKeyHex.mapValues(\.withoutTailnetNodeID)
    }

    func revokePeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        peersByKeyHex.removeValue(forKey: publicKey.hexString)
    }

    func containsPeer(publicKey: NoisePublicKey) async throws(NetworkAdapterError) -> Bool {
        let matched = peersByKeyHex[publicKey.hexString] != nil
        await pauseIfArmed(.containsPeer)
        return matched
    }

    @discardableResult
    private func pauseIfArmed(_ operation: GateOperation) async -> Bool {
        guard armedGate == operation else {
            return false
        }
        armedGate = nil
        hasEnteredGate = true
        resumeGateEnteredWaiter()
        guard !hasReleasedGate else {
            return true
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if hasReleasedGate || Task.isCancelled {
                    continuation.resume()
                } else {
                    releaseWaiter = continuation
                }
            }
        } onCancel: {
            Task { await self.releaseGate() }
        }
        return true
    }
}
