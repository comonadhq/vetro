/// The MagicDNS suffix of one tailnet, such as `tail1a2b3.ts.net`: lowercase DNS labels that end in `ts.net`.
public struct TailnetDomain: Hashable, Sendable {
    public static let maxByteCount = 253
    private static let magicDNSLabels = ["ts", "net"]

    public let rawValue: String

    public init(validating raw: String) throws(TailnetParseError) {
        let labels = raw.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard raw.utf8.count <= Self.maxByteCount,
              labels.count > Self.magicDNSLabels.count,
              Array(labels.suffix(Self.magicDNSLabels.count)) == Self.magicDNSLabels,
              labels.allSatisfy({ (try? TailnetNodeName(validating: $0)) != nil })
        else {
            throw .invalidDomain(raw)
        }
        rawValue = raw
    }
}

/// The pairing route to the Tailnet Node of a Host, written `ts://<node>.<tailnet>.ts.net`.
/// The route has no port. The Host relay listens on `vetroPort`.
public struct TailnetRoute: Hashable, Sendable {
    public static let scheme = "ts"
    public static let vetroPort: UInt16 = 47800

    public let node: TailnetNodeName
    public let domain: TailnetDomain

    public init(node: TailnetNodeName, domain: TailnetDomain) {
        self.node = node
        self.domain = domain
    }

    /// Parses a MagicDNS name such as `studio-vetro.tail1a2b3.ts.net.`, with or without the root dot.
    public init(magicDNSName raw: String) throws(TailnetParseError) {
        let name = raw.lowercased()
        let relativeName = name.hasSuffix(".") ? String(name.dropLast()) : name
        guard let separator = relativeName.firstIndex(of: ".") else {
            throw .invalidRoute(raw)
        }
        do {
            node = try TailnetNodeName(validating: String(relativeName[..<separator]))
            domain = try TailnetDomain(validating: String(relativeName[relativeName.index(after: separator)...]))
        } catch {
            throw .invalidRoute(raw)
        }
    }

    public var magicDNSName: String {
        "\(node.rawValue).\(domain.rawValue)"
    }

    public var canonicalString: String {
        "\(Self.scheme)://\(magicDNSName)"
    }

    /// Parses `ts://<node>.<tailnet>.ts.net`. Rejects a port, a path, a query, an IP literal and other schemes.
    public static func parse(_ raw: String) throws(TailnetParseError) -> Self {
        let lowercased = raw.lowercased()
        let prefix = "\(scheme)://"
        guard lowercased.hasPrefix(prefix), !lowercased.hasSuffix(".") else {
            throw .invalidRoute(raw)
        }
        do {
            return try Self(magicDNSName: String(lowercased.dropFirst(prefix.count)))
        } catch {
            throw .invalidRoute(raw)
        }
    }
}
