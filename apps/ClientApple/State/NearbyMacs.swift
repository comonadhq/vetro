import Foundation
import NetworkAdapters

extension WorkspaceStore {
    var newNearbyMacs: [DiscoveredLocalHost] {
        let paired = Set(pairedHosts.map { String($0.publicKeyHex.prefix(16)) })
        return discoveredHosts.filter { !paired.contains($0.hostPublicKeyFingerprint) }
    }
}
