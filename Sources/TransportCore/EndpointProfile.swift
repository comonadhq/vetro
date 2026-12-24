import Foundation

public enum TransportError: Error, Equatable, Sendable {
    case invalidEndpoint(String)
    case noAvailableRoutes
    case retriesExhausted
}

public enum TransportRoute: Equatable, Hashable, Sendable {
    case localNetwork(host: String, port: UInt16)
    case tailnet(TailnetRoute)
    case cloudflareNamedTunnel(hostname: String)
    case cloudflareQuickTunnel(hostname: String)

    public var priorityRank: Int {
        switch self {
        case .localNetwork:
            0
        case .tailnet:
            1
        case .cloudflareNamedTunnel:
            2
        case .cloudflareQuickTunnel:
            3
        }
    }

    public var usesDualWebSocket: Bool {
        switch self {
        case .localNetwork, .tailnet:
            false
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            true
        }
    }

    public var canonicalString: String {
        switch self {
        case let .localNetwork(host, port):
            "lan://\(Self.formatHostForURI(host)):\(port)"
        case let .tailnet(route):
            route.canonicalString
        case let .cloudflareNamedTunnel(hostname):
            "cf://\(hostname)"
        case let .cloudflareQuickTunnel(hostname):
            "cfq://\(hostname)"
        }
    }

    public static func parse(_ raw: String) throws(TransportError) -> Self {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 256 else {
            throw .invalidEndpoint("endpoint length out of bounds")
        }
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let rawHost = components.host
        else {
            throw .invalidEndpoint("malformed endpoint")
        }
        let host = stripBrackets(rawHost)
        guard isSafeHost(host), hasOnlyHostAndPort(components) else {
            throw .invalidEndpoint("malformed endpoint")
        }

        switch scheme {
        case "lan":
            let port = try validatedPort(components.port)
            return .localNetwork(host: host, port: port)
        case TailnetRoute.scheme:
            do {
                return try .tailnet(TailnetRoute.parse(trimmed))
            } catch {
                throw .invalidEndpoint("tailnet route must be ts://<node>.<tailnet>.ts.net")
            }
        case "cf":
            guard components.port == nil, !host.contains(":") else {
                throw .invalidEndpoint("cloudflare tunnel endpoints must not include custom ports")
            }
            return .cloudflareNamedTunnel(hostname: host.lowercased())
        case "cfq":
            let lower = host.lowercased()
            guard components.port == nil,
                  lower.hasSuffix(".trycloudflare.com"),
                  CloudflareHostname(validating: lower)?.rawValue == lower
            else {
                throw .invalidEndpoint("quick tunnel host must end with .trycloudflare.com")
            }
            return .cloudflareQuickTunnel(hostname: lower)
        default:
            throw .invalidEndpoint("unsupported endpoint scheme \(scheme)")
        }
    }

    private static func formatHostForURI(_ host: String) -> String {
        if host.contains(":"), !host.hasPrefix("[") {
            return "[\(host)]"
        }
        return host
    }

    private static func stripBrackets(_ host: String) -> String {
        if host.hasPrefix("["), host.hasSuffix("]"), host.count > 2 {
            return String(host.dropFirst().dropLast())
        }
        return host
    }

    private static func validatedPort(_ rawPort: Int?) throws(TransportError) -> UInt16 {
        guard let rawPort, rawPort >= 1, rawPort <= Int(UInt16.max) else {
            throw .invalidEndpoint("port must be between 1 and 65535")
        }
        return UInt16(rawPort)
    }

    private static func hasOnlyHostAndPort(_ components: URLComponents) -> Bool {
        components.user == nil
            && components.password == nil
            && (components.path.isEmpty || components.path == "/")
            && components.query == nil
            && components.fragment == nil
    }

    private static func isSafeHost(_ host: String) -> Bool {
        guard !host.isEmpty, host.count <= 253 else {
            return false
        }
        for scalar in host.unicodeScalars {
            let isAlnum = CharacterSet.alphanumerics.contains(scalar)
            let isAllowedPunctuation = scalar == "." || scalar == "-" || scalar == ":"
            if !isAlnum, !isAllowedPunctuation {
                return false
            }
        }
        return true
    }
}
