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
        case biometricBinding
        case addressTimes
        case typedEndpoint
    }

    private static let currentSetTokenEncoding = "currentSetToken"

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
        let encodedBinding = try container.decodeIfPresent(String.self, forKey: .biometricBinding)
        let legacyState = try container.decodeIfPresent(Data.self, forKey: .biometricState)
        let biometricBinding: PairingBiometricBinding = if encodedBinding == Self.currentSetTokenEncoding {
            .currentSetToken(stateHash: legacyState)
        } else if let legacyState {
            .legacyStateHash(legacyState)
        } else {
            .none
        }
        self.init(
            hostName: hostName,
            publicKeyHex: publicKeyHex,
            endpoints: endpoints,
            pairedAtUnixSeconds: pairedAt,
            lastConnectedAtUnixSeconds: lastConnected,
            groupID: groupID,
            stableNodeID: stableNodeID,
            signerLoginName: signerLoginName,
            wakeMACAddresses: rawMACs,
            biometricBinding: biometricBinding,
            addressTimes: (try? container.decode([String: Int64].self, forKey: .addressTimes)) ?? [:],
            typedEndpoint: try? container.decode(String.self, forKey: .typedEndpoint)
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
        switch biometricBinding {
        case .none:
            break
        case let .legacyStateHash(data):
            try container.encode(data, forKey: .biometricState)
        case let .currentSetToken(stateHash):
            try container.encode(Self.currentSetTokenEncoding, forKey: .biometricBinding)
            try container.encodeIfPresent(stateHash, forKey: .biometricState)
        }
        if !addressTimes.isEmpty {
            try container.encode(addressTimes, forKey: .addressTimes)
        }
        try container.encodeIfPresent(typedEndpoint, forKey: .typedEndpoint)
    }

    var parsedWakeMACAddresses: [MACAddress] {
        HostWakeInfo.firstUniqueAddresses(in: wakeMACAddresses.compactMap { try? MACAddress(parsing: $0) })
    }

    func updatingWakeMACAddresses(_ next: [String]) -> Self {
        var updated = self
        updated.wakeMACAddresses = Self.normalizeWakeMACStrings(next)
        return updated
    }

    static func normalizeWakeMACStrings(_ rawValues: [String]) -> [String] {
        HostWakeInfo.firstUniqueAddresses(in: rawValues.compactMap { try? MACAddress(parsing: $0) })
            .map(\.canonicalString)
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

    @discardableResult
    func updateBiometricBinding(
        publicKeyHex: String,
        binding: PairingBiometricBinding
    ) throws(ClientKeychainError) -> PairedHostRecord? {
        var hosts = try loadHosts()
        guard let index = hosts.firstIndex(where: { $0.publicKeyHex == publicKeyHex }) else {
            return nil
        }
        guard hosts[index].biometricBinding != binding else {
            return hosts[index]
        }
        let updated = hosts[index].updatingBiometricBinding(binding)
        hosts[index] = updated
        try persist(hosts)
        return updated
    }
}
