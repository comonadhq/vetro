public enum TailnetParseError: Error, Equatable, Sendable {
    case invalidNodeName(String)
    case invalidStableNodeID(String)
    case invalidDomain(String)
    case invalidRoute(String)
}

/// A MagicDNS node label: 1 to 63 bytes of `a-z`, `0-9` and `-`, with no leading or trailing `-`.
public struct TailnetNodeName: Hashable, Sendable {
    public static let maxByteCount = 63
    private static let vetroLabel = "vetro"
    private static let hyphen = UInt8(ascii: "-")

    public let rawValue: String

    public init(validating raw: String) throws(TailnetParseError) {
        guard (1 ... Self.maxByteCount).contains(raw.utf8.count),
              raw.utf8.allSatisfy(Self.isLabelByte),
              raw.utf8.first != Self.hyphen,
              raw.utf8.last != Self.hyphen
        else {
            throw .invalidNodeName(raw)
        }
        rawValue = raw
    }

    private init(builtLabel: String) {
        rawValue = builtLabel
    }

    /// Returns `<device>-vetro` for a device name that a person types or that the OS reports.
    /// This function lowercases the name.
    /// It changes each run of characters that are not ASCII letters or digits to one `-`.
    /// It cuts the device part so that the full label fits in 63 bytes.
    /// A name with no ASCII letter or digit gives `vetro`.
    public static func vetroNode(deviceName: String) -> Self {
        let suffix = "-" + vetroLabel
        var devicePart = alphanumericRuns(of: deviceName).prefix(maxByteCount - suffix.utf8.count)
        if devicePart.last == "-" {
            devicePart = devicePart.dropLast()
        }
        guard !devicePart.isEmpty else {
            return Self(builtLabel: vetroLabel)
        }
        return Self(builtLabel: String(devicePart) + suffix)
    }

    private static func isLabelByte(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a") ... UInt8(ascii: "z")).contains(byte)
            || (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains(byte)
            || byte == hyphen
    }

    private static func alphanumericRuns(of deviceName: String) -> String {
        var label = ""
        var hasPendingSeparator = false
        for character in deviceName.lowercased() {
            guard character.isASCII, character.isLetter || character.isNumber else {
                hasPendingSeparator = true
                continue
            }
            if hasPendingSeparator, !label.isEmpty {
                label.append("-")
            }
            label.append(character)
            hasPendingSeparator = false
        }
        return label
    }
}

/// A Tailscale stable node ID: 1 to 64 ASCII letters or digits, the same rule as the Pairing QR `nid` field.
public struct TailnetStableNodeID: Hashable, Sendable {
    public static let maxLength = 64

    public let rawValue: String

    public init(validating raw: String) throws(TailnetParseError) {
        guard (1 ... Self.maxLength).contains(raw.utf8.count),
              raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else {
            throw .invalidStableNodeID(raw)
        }
        rawValue = raw
    }
}
