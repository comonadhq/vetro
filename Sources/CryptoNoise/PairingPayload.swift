import Foundation

public struct PairingPayload: Equatable, Sendable {
    public static let currentVersion = 2
    public static let maxEndpoints = 8
    public static let maxEndpointLength = 256
    public static let maxHostNameLength = 64
    public static let maxStableNodeIDLength = 64
    public static let maxSignerLoginNameByteCount = 254
    public static let maxWakeMACAddresses = 4

    public let hostPublicKey: NoisePublicKey
    public let preSharedKey: NoisePreSharedKey
    public let expiresAtUnixSeconds: Int64
    public let endpoints: [String]
    public let hostName: String
    public let stableNodeID: String?
    public let signerLoginName: String?
    public let wakeMACAddresses: [String]

    public init(
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey,
        expiresAtUnixSeconds: Int64,
        endpoints: [String],
        hostName: String,
        stableNodeID: String? = nil,
        signerLoginName: String? = nil,
        wakeMACAddresses: [String] = []
    ) throws(NoiseError) {
        guard !endpoints.isEmpty, endpoints.count <= Self.maxEndpoints else {
            throw .invalidPairingPayload("endpoints count must be between 1 and \(Self.maxEndpoints)")
        }
        for endpoint in endpoints {
            guard !endpoint.isEmpty, endpoint.count <= Self.maxEndpointLength, !endpoint.contains(",") else {
                throw .invalidPairingPayload("invalid endpoint entry")
            }
        }
        let trimmedName = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty, trimmedName.count <= Self.maxHostNameLength else {
            throw .invalidPairingPayload("hostName must be 1 to \(Self.maxHostNameLength) characters")
        }
        if let stableNodeID, !Self.isValidStableNodeID(stableNodeID) {
            throw .invalidPairingPayload(
                "stable node ID must be 1 to \(Self.maxStableNodeIDLength) ASCII letters or digits"
            )
        }
        if let signerLoginName, !Self.isValidSignerLoginName(signerLoginName) {
            throw .invalidPairingPayload(
                "signer login name must be 1 to \(Self.maxSignerLoginNameByteCount) UTF-8 bytes "
                    + "with no whitespace, control character or comma"
            )
        }
        guard wakeMACAddresses.count <= Self.maxWakeMACAddresses else {
            throw .invalidPairingPayload("wake MAC count must be at most \(Self.maxWakeMACAddresses)")
        }
        var canonicalMACs: [String] = []
        var seenMACs: Set<String> = []
        for rawMAC in wakeMACAddresses {
            guard let normalized = Self.canonicalUnicastMACAddress(rawMAC) else {
                throw .invalidPairingPayload("invalid wake MAC address")
            }
            guard seenMACs.insert(normalized).inserted else {
                throw .invalidPairingPayload("duplicate wake MAC address")
            }
            canonicalMACs.append(normalized)
        }
        let fieldValues = [trimmedName] + endpoints + [stableNodeID, signerLoginName].compactMap(\.self)
        guard !fieldValues.contains(where: Self.isTailnetAuthKey) else {
            throw .invalidPairingPayload("field value must not be a tailnet auth key")
        }
        self.hostPublicKey = hostPublicKey
        self.preSharedKey = preSharedKey
        self.expiresAtUnixSeconds = expiresAtUnixSeconds
        self.endpoints = endpoints
        self.hostName = trimmedName
        self.stableNodeID = stableNodeID
        self.signerLoginName = signerLoginName
        self.wakeMACAddresses = canonicalMACs
    }

    public func encodeURI() -> String {
        var components = URLComponents()
        components.scheme = "vetro"
        components.host = "pair"
        let requiredItems = [
            URLQueryItem(name: "v", value: String(Self.currentVersion)),
            URLQueryItem(name: "k", value: hostPublicKey.base64URLString),
            URLQueryItem(name: "p", value: preSharedKey.base64URLString),
            URLQueryItem(name: "e", value: String(expiresAtUnixSeconds)),
            URLQueryItem(name: "ep", value: endpoints.joined(separator: ",")),
            URLQueryItem(name: "n", value: hostName)
        ]
        let optionalItems = [
            stableNodeID.map { URLQueryItem(name: "nid", value: $0) },
            signerLoginName.map { URLQueryItem(name: "acct", value: $0) },
            wakeMACAddresses.isEmpty ? nil : URLQueryItem(name: "mac", value: wakeMACAddresses.joined(separator: ","))
        ].compactMap(\.self)
        components.queryItems = requiredItems + optionalItems
        return components.string ?? ""
    }

    public static func decodeURI(_ uri: String, nowUnixSeconds: Int64) throws(NoiseError) -> Self {
        let fields = try parseQueryFields(from: uri)
        let required = try parseRequiredFields(fields, nowUnixSeconds: nowUnixSeconds)
        let wakeMACAddresses = try parseWakeMACQueryParameter(fields["mac"])
        return try Self(
            hostPublicKey: required.hostKey,
            preSharedKey: required.psk,
            expiresAtUnixSeconds: required.expiresAt,
            endpoints: required.endpoints,
            hostName: required.hostName,
            stableNodeID: fields["nid"],
            signerLoginName: fields["acct"],
            wakeMACAddresses: wakeMACAddresses
        )
    }

    private struct RequiredURIFields {
        let hostKey: NoisePublicKey
        let psk: NoisePreSharedKey
        let expiresAt: Int64
        let endpoints: [String]
        let hostName: String
    }

    private static func parseQueryFields(from uri: String) throws(NoiseError) -> [String: String] {
        guard uri.count <= 4096 else {
            throw .invalidPairingPayload("URI exceeds maximum length")
        }
        guard let components = URLComponents(string: uri),
              components.scheme == "vetro",
              components.host == "pair",
              let items = components.queryItems
        else {
            throw .invalidPairingPayload("invalid URI structure")
        }
        try requireCurrentVersion(items.first { $0.name == "v" }?.value)
        guard components.user == nil,
              components.password == nil,
              components.port == nil,
              components.path.isEmpty || components.path == "/",
              components.fragment == nil
        else {
            throw .invalidPairingPayload("unexpected URI component")
        }
        var names: Set<String> = []
        var fields: [String: String] = [:]
        for item in items {
            guard names.insert(item.name).inserted else {
                throw .invalidPairingPayload("duplicate field \(item.name)")
            }
            fields[item.name] = item.value
        }
        return fields
    }

    private static func requireCurrentVersion(_ rawVersion: String?) throws(NoiseError) {
        guard let rawVersion, let version = Int(rawVersion) else {
            throw .invalidPairingPayload("missing version")
        }
        guard version == currentVersion else {
            throw .unsupportedPairingVersion(version)
        }
    }

    private static func parseRequiredFields(
        _ fields: [String: String],
        nowUnixSeconds: Int64
    ) throws(NoiseError) -> RequiredURIFields {
        guard let keyString = fields["k"] else {
            throw .invalidPairingPayload("missing host key")
        }
        guard let pskString = fields["p"] else {
            throw .invalidPairingPayload("missing pre-shared key")
        }
        guard let expiryString = fields["e"], let expiresAt = Int64(expiryString) else {
            throw .invalidPairingPayload("missing expiry")
        }
        guard expiresAt > nowUnixSeconds else {
            throw .pairingExpired
        }
        guard let endpointList = fields["ep"] else {
            throw .invalidPairingPayload("missing endpoints")
        }
        guard let hostName = fields["n"] else {
            throw .invalidPairingPayload("missing host name")
        }
        let hostKey = try NoisePublicKey(rawBytes: NoiseEncoding.decodeBase64URL(keyString))
        let psk = try NoisePreSharedKey(rawBytes: NoiseEncoding.decodeBase64URL(pskString))
        let endpoints = endpointList.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        return RequiredURIFields(
            hostKey: hostKey,
            psk: psk,
            expiresAt: expiresAt,
            endpoints: endpoints,
            hostName: hostName
        )
    }

    private static func parseWakeMACQueryParameter(_ macList: String?) throws(NoiseError) -> [String] {
        guard let macList else {
            return []
        }
        guard !macList.isEmpty else {
            throw .invalidPairingPayload("empty wake MAC list")
        }
        return macList.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    }

    private static func isValidStableNodeID(_ value: String) -> Bool {
        (1 ... maxStableNodeIDLength).contains(value.count)
            && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// True for a login name that a pairing code can hold.
    public static func isValidSignerLoginName(_ value: String) -> Bool {
        (1 ... maxSignerLoginNameByteCount).contains(value.utf8.count)
            && !value.unicodeScalars.contains { scalar in
                scalar.properties.isWhitespace || scalar.properties.generalCategory == .control || scalar == ","
            }
    }

    private static func isTailnetAuthKey(_ value: String) -> Bool {
        value.lowercased().hasPrefix("tskey-")
    }

    private static func canonicalUnicastMACAddress(_ value: String) -> String? {
        let utf8 = Array(value.utf8)
        guard utf8.count == 17 else {
            return nil
        }
        let separator = utf8[2]
        guard separator == UInt8(ascii: ":") || separator == UInt8(ascii: "-") else {
            return nil
        }
        var octets: [UInt8] = []
        octets.reserveCapacity(6)
        for index in 0 ..< 6 {
            let offset = index * 3
            if index > 0, utf8[offset - 1] != separator {
                return nil
            }
            guard let high = hexNibble(utf8[offset]), let low = hexNibble(utf8[offset + 1]) else {
                return nil
            }
            octets.append((high << 4) | low)
        }
        guard octets.contains(where: { $0 != 0 }), (octets[0] & 0x01) == 0 else {
            return nil
        }
        let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
        var canonical: [UInt8] = []
        canonical.reserveCapacity(17)
        for (index, byte) in octets.enumerated() {
            if index > 0 {
                canonical.append(UInt8(ascii: ":"))
            }
            canonical.append(hexDigits[Int(byte >> 4)])
            canonical.append(hexDigits[Int(byte & 0x0F)])
        }
        return String(canonical.map { Character(UnicodeScalar($0)) })
    }

    private static func hexNibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0") ... UInt8(ascii: "9"):
            byte - UInt8(ascii: "0")
        case UInt8(ascii: "a") ... UInt8(ascii: "f"):
            byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A") ... UInt8(ascii: "F"):
            byte - UInt8(ascii: "A") + 10
        default:
            nil
        }
    }
}
