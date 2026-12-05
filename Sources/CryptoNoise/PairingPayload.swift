import Foundation

public struct PairingPayload: Equatable, Sendable {
    public static let currentVersion = 2
    public static let maxEndpoints = 8
    public static let maxEndpointLength = 256
    public static let maxHostNameLength = 64
    public static let maxStableNodeIDLength = 64
    public static let maxSignerLoginNameByteCount = 254

    public let hostPublicKey: NoisePublicKey
    public let preSharedKey: NoisePreSharedKey
    public let expiresAtUnixSeconds: Int64
    public let endpoints: [String]
    public let hostName: String
    public let stableNodeID: String?
    public let signerLoginName: String?

    public init(
        hostPublicKey: NoisePublicKey,
        preSharedKey: NoisePreSharedKey,
        expiresAtUnixSeconds: Int64,
        endpoints: [String],
        hostName: String,
        stableNodeID: String? = nil,
        signerLoginName: String? = nil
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
            signerLoginName.map { URLQueryItem(name: "acct", value: $0) }
        ].compactMap(\.self)
        components.queryItems = requiredItems + optionalItems
        return components.string ?? ""
    }

    public static func decodeURI(_ uri: String, nowUnixSeconds: Int64) throws(NoiseError) -> Self {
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

        var fields: [String: String] = [:]
        for item in items {
            if let value = item.value {
                fields[item.name] = value
            }
        }

        guard let versionString = fields["v"], let version = Int(versionString) else {
            throw .invalidPairingPayload("missing version")
        }
        guard version == currentVersion else {
            throw .unsupportedPairingVersion(version)
        }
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

        return try Self(
            hostPublicKey: hostKey,
            preSharedKey: psk,
            expiresAtUnixSeconds: expiresAt,
            endpoints: endpoints,
            hostName: hostName,
            stableNodeID: fields["nid"],
            signerLoginName: fields["acct"]
        )
    }

    private static func isValidStableNodeID(_ value: String) -> Bool {
        (1 ... maxStableNodeIDLength).contains(value.count)
            && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    private static func isValidSignerLoginName(_ value: String) -> Bool {
        (1 ... maxSignerLoginNameByteCount).contains(value.utf8.count)
            && !value.unicodeScalars.contains { scalar in
                scalar.properties.isWhitespace || scalar.properties.generalCategory == .control || scalar == ","
            }
    }

    private static func isTailnetAuthKey(_ value: String) -> Bool {
        value.lowercased().hasPrefix("tskey-")
    }
}
