import CoreProtocol
import Foundation

extension PairedHostRecord: Codable {
    enum CodingKeys: String, CodingKey {
        case hostName
        case publicKeyHex
        case endpoints
        case pairedAtUnixSeconds
        case lastConnectedAtUnixSeconds
        case groupID
        case stableNodeID
        case signerLoginName
        case wakeMACAddresses
        case biometricState
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hostName = try container.decode(String.self, forKey: .hostName)
        let publicKeyHex = try container.decode(String.self, forKey: .publicKeyHex)
        let endpoints = try container.decode([String].self, forKey: .endpoints)
        let pairedAt = try container.decode(Int64.self, forKey: .pairedAtUnixSeconds)
        let lastConnected = try container.decodeIfPresent(Int64.self, forKey: .lastConnectedAtUnixSeconds)
        let groupID = try container.decodeIfPresent(String.self, forKey: .groupID)
        let stableNodeID = try container.decodeIfPresent(String.self, forKey: .stableNodeID)
        let signerLoginName = try container.decodeIfPresent(String.self, forKey: .signerLoginName)
        let rawMACs = try container.decodeIfPresent([String].self, forKey: .wakeMACAddresses) ?? []
        try self.init(
            hostName: hostName,
            publicKeyHex: publicKeyHex,
            endpoints: endpoints,
            pairedAtUnixSeconds: pairedAt,
            lastConnectedAtUnixSeconds: lastConnected,
            groupID: groupID,
            stableNodeID: stableNodeID,
            signerLoginName: signerLoginName,
            wakeMACAddresses: rawMACs,
            biometricState: container.decodeIfPresent(Data.self, forKey: .biometricState)
        )
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hostName, forKey: .hostName)
        try container.encode(publicKeyHex, forKey: .publicKeyHex)
        try container.encode(endpoints, forKey: .endpoints)
        try container.encode(pairedAtUnixSeconds, forKey: .pairedAtUnixSeconds)
        try container.encodeIfPresent(lastConnectedAtUnixSeconds, forKey: .lastConnectedAtUnixSeconds)
        try container.encodeIfPresent(groupID, forKey: .groupID)
        try container.encodeIfPresent(stableNodeID, forKey: .stableNodeID)
        try container.encodeIfPresent(signerLoginName, forKey: .signerLoginName)
        try container.encode(wakeMACAddresses, forKey: .wakeMACAddresses)
        try container.encodeIfPresent(biometricState, forKey: .biometricState)
    }

    var parsedWakeMACAddresses: [MACAddress] {
        var unique: [MACAddress] = []
        var seen: Set<MACAddress> = []
        for raw in wakeMACAddresses {
            guard let parsed = try? MACAddress(parsing: raw), seen.insert(parsed).inserted else {
                continue
            }
            unique.append(parsed)
            if unique.count == HostWakeInfo.maxMACAddresses {
                break
            }
        }
        return unique
    }

    func updatingWakeMACAddresses(_ next: [String]) -> Self {
        var updated = self
        updated.wakeMACAddresses = Self.normalizeWakeMACStrings(next)
        return updated
    }

    static func normalizeWakeMACStrings(_ rawValues: [String]) -> [String] {
        var unique: [String] = []
        var seen: Set<String> = []
        for raw in rawValues {
            guard let parsed = try? MACAddress(parsing: raw) else {
                continue
            }
            let canonical = parsed.canonicalString
            guard seen.insert(canonical).inserted else {
                continue
            }
            unique.append(canonical)
            if unique.count == HostWakeInfo.maxMACAddresses {
                break
            }
        }
        return unique
    }
}

extension PairedHostStore {
    @discardableResult
    func updateWakeMACAddresses(
        publicKeyHex: String,
        macAddresses: [MACAddress]
    ) throws(ClientKeychainError) -> PairedHostRecord? {
        guard !macAddresses.isEmpty else {
            return nil
        }
        var hosts = try loadHosts()
        guard let index = hosts.firstIndex(where: { $0.publicKeyHex == publicKeyHex }) else {
            return nil
        }
        let merged = macAddresses.map(\.canonicalString) + hosts[index].wakeMACAddresses
        let updated = hosts[index].updatingWakeMACAddresses(merged)
        guard updated.wakeMACAddresses != hosts[index].wakeMACAddresses else {
            return hosts[index]
        }
        hosts[index] = updated
        try persist(hosts)
        return updated
    }
}
