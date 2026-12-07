import CryptoNoise
import Foundation

public protocol RevokeMarkStore: Sendable {
    func loadMarks() async throws(NetworkAdapterError) -> [NoisePublicKey]
    func saveMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError)
    func clearMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError)
}

public actor InMemoryRevokeMarkStore: RevokeMarkStore {
    private var markedKeysByHex: Set<String> = []

    public init(initialMarks: [NoisePublicKey] = []) {
        for key in initialMarks {
            markedKeysByHex.insert(key.hexString)
        }
    }

    public func loadMarks() async throws(NetworkAdapterError) -> [NoisePublicKey] {
        try decodeMarkHexes(markedKeysByHex)
    }

    public func saveMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        markedKeysByHex.insert(publicKey.hexString)
    }

    public func clearMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        markedKeysByHex.remove(publicKey.hexString)
    }
}

public actor FileRevokeMarkStore: RevokeMarkStore {
    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func loadMarks() async throws(NetworkAdapterError) -> [NoisePublicKey] {
        try decodeMarkHexes(readMarkHexes())
    }

    public func saveMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        var hexes = try readMarkHexes()
        if hexes.insert(publicKey.hexString).inserted {
            try writeMarkHexes(hexes)
        }
    }

    public func clearMark(for publicKey: NoisePublicKey) async throws(NetworkAdapterError) {
        var hexes = try readMarkHexes()
        guard hexes.remove(publicKey.hexString) != nil else {
            return
        }
        try writeMarkHexes(hexes)
    }

    private func readMarkHexes() throws(NetworkAdapterError) -> Set<String> {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw .peerPersistenceFailed("Failed to read revoke marks: \(error)")
        }
        do {
            return try Set(JSONDecoder().decode([String].self, from: data))
        } catch {
            throw .peerPersistenceFailed("Failed to decode revoke marks")
        }
    }

    private func writeMarkHexes(_ hexes: Set<String>) throws(NetworkAdapterError) {
        if hexes.isEmpty {
            do {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    try FileManager.default.removeItem(at: fileURL)
                }
            } catch {
                throw .peerPersistenceFailed("Failed to remove revoke marks: \(error)")
            }
            return
        }
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(hexes.sorted())
        } catch {
            throw .peerPersistenceFailed("Failed to encode revoke marks")
        }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try encoded.write(to: fileURL, options: .atomic)
        } catch {
            throw .peerPersistenceFailed("Failed to write revoke marks: \(error)")
        }
    }
}

private func decodeMarkHexes(_ hexes: Set<String>) throws(NetworkAdapterError) -> [NoisePublicKey] {
    var keys: [NoisePublicKey] = []
    keys.reserveCapacity(hexes.count)
    for hex in hexes.sorted() {
        do {
            try keys.append(NoisePublicKey(hexString: hex))
        } catch {
            throw .peerPersistenceFailed("Failed to decode revoke mark key")
        }
    }
    return keys
}
