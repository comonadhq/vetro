import Foundation

public enum TailnetParseError: Error, Equatable, Sendable {
    case invalidNodeName(String)
    case invalidDomain(String)
    case invalidRoute(String)
    case invalidLoginURL(String)
}

/// A MagicDNS node label: 1 to 63 bytes of `a-z`, `0-9` and `-`, with no leading or trailing `-`.
public struct TailnetNodeName: Hashable, Sendable {
    public static let maxBytes = 63
    public static let vetroSuffix = "-vetro"

    public let rawValue: String

    public init(validating _: String) throws(TailnetParseError) {
        fatalError("not implemented")
    }

    /// Returns `<device>-vetro` for a user-visible device name.
    /// The function lowercases the device part, keeps only `a-z`, `0-9` and `-`, and cuts it
    /// so that the full label keeps the `-vetro` suffix within 63 bytes. An empty part gives `vetro`.
    public static func vetroNode(deviceName _: String) -> Self {
        fatalError("not implemented")
    }
}

/// The MagicDNS suffix of one tailnet, such as `tail1a2b3.ts.net`.
public struct TailnetDomain: Hashable, Sendable {
    public static let magicDNSSuffix = ".ts.net"

    public let rawValue: String

    public init(validating _: String) throws(TailnetParseError) {
        fatalError("not implemented")
    }
}

/// The pairing route to the Tailnet Node of a Host, written `ts://<node>.<tailnet>.ts.net`.
/// The route has no port. The Host relay listens on `vetroPort` on each of its tailnet addresses.
/// The domain tells the Client which tailnet the Host joined. It is a sign-in hint, not a check.
public struct TailnetRoute: Hashable, Sendable {
    public static let scheme = "ts"
    public static let vetroPort: UInt16 = 47800

    public let node: TailnetNodeName
    public let domain: TailnetDomain

    public init(node: TailnetNodeName, domain: TailnetDomain) {
        self.node = node
        self.domain = domain
    }

    public var magicDNSName: String {
        fatalError("not implemented")
    }

    public var canonicalString: String {
        fatalError("not implemented")
    }

    /// Parses `ts://<node>.<tailnet>.ts.net`. Rejects a port, a path, an IP literal and other schemes.
    public static func parse(_: String) throws(TailnetParseError) -> Self {
        fatalError("not implemented")
    }
}
