import Foundation

public struct CloudflareTunnelCredentials: Codable, Equatable, Sendable, CustomStringConvertible,
    CustomDebugStringConvertible {
    public let accountTag: String
    public let tunnelSecret: String
    public let tunnelID: String

    private enum CodingKeys: String, CodingKey {
        case accountTag = "AccountTag"
        case tunnelSecret = "TunnelSecret"
        case tunnelID = "TunnelID"
    }

    public init(accountTag: String, tunnelSecret: String, tunnelID: String) throws(CloudflareOriginCertError) {
        let trimmedTag = accountTag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isCloudflareIdentifier(trimmedTag) else {
            throw .missingField("AccountTag")
        }
        let trimmedID = tunnelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let uuid = UUID(uuidString: trimmedID) else {
            throw .missingField("TunnelID")
        }
        let trimmedSecret = tunnelSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let secretBytes = Data(base64Encoded: trimmedSecret), secretBytes.count >= 32 else {
            throw .missingField("TunnelSecret")
        }
        self.accountTag = trimmedTag
        self.tunnelSecret = trimmedSecret
        self.tunnelID = uuid.uuidString.lowercased()
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawTag = try container.decode(String.self, forKey: .accountTag)
        let rawSecret = try container.decode(String.self, forKey: .tunnelSecret)
        let rawID = try container.decode(String.self, forKey: .tunnelID)
        try self.init(accountTag: rawTag, tunnelSecret: rawSecret, tunnelID: rawID)
    }

    public static func decode(from data: Data) -> Result<Self, CloudflareOriginCertError> {
        do {
            let decoded = try JSONDecoder().decode(Self.self, from: data)
            return .success(decoded)
        } catch let certError as CloudflareOriginCertError {
            return .failure(certError)
        } catch {
            return .failure(.malformedJSON)
        }
    }

    public func encodedJSONString() throws(CloudflareOriginCertError) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        do {
            let data = try encoder.encode(self)
            guard let text = String(data: data, encoding: .utf8) else {
                throw CloudflareOriginCertError.malformedJSON
            }
            return text
        } catch let certError as CloudflareOriginCertError {
            throw certError
        } catch {
            throw .malformedJSON
        }
    }

    public var description: String {
        "CloudflareTunnelCredentials(tunnelID: \(tunnelID), accountTag: \(accountTag), tunnelSecret: <redacted>)"
    }

    public var debugDescription: String {
        description
    }
}

private struct TunnelTokenDTO: Decodable {
    let accountTag: String
    let secret: Data
    let tunnelID: UUID

    private enum CodingKeys: String, CodingKey {
        case accountTag = "a"
        case secret = "s"
        case tunnelID = "t"
    }
}

public func cloudflareTunnelToken(in text: String) -> String? {
    guard let start = text.range(of: "eyJ")?.lowerBound else {
        return nil
    }
    let token = text[start...].filter { !$0.isWhitespace }
    guard let data = Data(base64Encoded: token),
          let content = try? JSONDecoder().decode(TunnelTokenDTO.self, from: data),
          !content.accountTag.isEmpty, !content.secret.isEmpty
    else {
        return nil
    }
    return token
}

public struct CloudflareTunnelCreateRecord: Equatable, Sendable {
    public let tunnelID: String
    public let name: String

    public init(tunnelID: String, name: String) {
        self.tunnelID = tunnelID
        self.name = name
    }
}

private struct TunnelCreateOutputDTO: Decodable {
    let id: String?
    let name: String?
}

public func parseCloudflaredCreateOutput(
    _ data: Data
) -> Result<CloudflareTunnelCreateRecord, CloudflareOriginCertError> {
    let decoded: TunnelCreateOutputDTO
    do {
        decoded = try JSONDecoder().decode(TunnelCreateOutputDTO.self, from: data)
    } catch {
        return .failure(.malformedJSON)
    }
    guard let rawID = decoded.id?.trimmingCharacters(in: .whitespacesAndNewlines),
          let uuid = UUID(uuidString: rawID)
    else {
        return .failure(.missingField("id"))
    }
    let name = decoded.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !name.isEmpty else {
        return .failure(.missingField("name"))
    }
    return .success(CloudflareTunnelCreateRecord(tunnelID: uuid.uuidString.lowercased(), name: name))
}

public struct CloudflareTunnelName: Equatable, Hashable, Sendable {
    public static let maxLength = 63
    public static let defaultSuffix = "-vetro"

    public let rawValue: String

    public init?(validating raw: String) {
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isValidDNSLabel(lowered) else {
            return nil
        }
        rawValue = lowered
    }

    public static func vetroTunnel(deviceName: String) -> Self {
        let maxPrefixLength = maxLength - defaultSuffix.count
        var slug = ""
        var lastWasHyphen = false
        for scalar in deviceName.lowercased().unicodeScalars {
            if (scalar.value >= 0x61 && scalar.value <= 0x7A) || (scalar.value >= 0x30 && scalar.value <= 0x39) {
                slug.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !slug.isEmpty, !lastWasHyphen {
                slug.append("-")
                lastWasHyphen = true
            }
            if slug.count >= maxPrefixLength {
                break
            }
        }
        let cleaned = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let prefix = cleaned.isEmpty ? "mac" : cleaned
        let candidate = "\(prefix)\(defaultSuffix)"
        return Self(validating: candidate) ?? Self(fallbackValid: "mac-vetro")
    }

    public func withDisambiguator(_ suffix: String) -> Self {
        let cleanSuffix = suffix.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        guard !cleanSuffix.isEmpty else {
            return self
        }
        let trimmedSuffix = String(cleanSuffix.prefix(8))
        let maxBase = max(1, Self.maxLength - trimmedSuffix.count - 1)
        let base = String(rawValue.prefix(maxBase)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let candidate = "\(base.isEmpty ? "mac" : base)-\(trimmedSuffix)"
        return Self(validating: candidate) ?? self
    }

    private init(fallbackValid: String) {
        rawValue = fallbackValid
    }
}

public struct CloudflareHostname: Equatable, Hashable, Sendable {
    public static let maxLength = 253

    public let rawValue: String

    public init?(validating raw: String) {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        guard !trimmed.isEmpty, trimmed.utf8.count <= Self.maxLength else {
            return nil
        }
        let labels = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ isValidDNSLabel(String($0)) }) else {
            return nil
        }
        rawValue = trimmed
    }

    public var transportRoute: TransportRoute {
        .cloudflareNamedTunnel(hostname: rawValue)
    }

    public static func make(subdomain: CloudflareTunnelName, zone: String) -> Self? {
        let cleanedZone = zone
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .lowercased()
        guard !cleanedZone.isEmpty else {
            return nil
        }
        return Self(validating: "\(subdomain.rawValue).\(cleanedZone)")
    }
}

public func renderCloudflaredIngressYAML(hostname: CloudflareHostname, loopbackPort: UInt16) -> String {
    """
    ingress:
      - hostname: \(hostname.rawValue)
        service: http://127.0.0.1:\(loopbackPort)
      - service: http_status:404
    """
}

private func isValidDNSLabel(_ label: String) -> Bool {
    guard !label.isEmpty, label.utf8.count <= CloudflareTunnelName.maxLength, let first = label.unicodeScalars.first,
          let last = label.unicodeScalars.last else {
        return false
    }
    let isASCIIAlnum: (UnicodeScalar) -> Bool = { scalar in
        (scalar.value >= 0x61 && scalar.value <= 0x7A) || (scalar.value >= 0x30 && scalar.value <= 0x39)
    }
    guard isASCIIAlnum(first), isASCIIAlnum(last) else {
        return false
    }
    return label.unicodeScalars.allSatisfy { isASCIIAlnum($0) || $0 == "-" }
}

func isCloudflareIdentifier(_ value: String) -> Bool {
    !value.isEmpty
        && value.count <= 128
        && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
}
