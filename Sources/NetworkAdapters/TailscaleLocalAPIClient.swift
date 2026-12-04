import Darwin
import Foundation
import Network
import TransportCore

public enum TailscaleAddressClassifier {
    public static func normalizeIPAddress(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count > 2 {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        if let zoneIndex = trimmed.firstIndex(of: "%") {
            trimmed = String(trimmed[..<zoneIndex])
        }
        if trimmed.hasPrefix("["), trimmed.hasSuffix("]"), trimmed.count > 2 {
            trimmed = String(trimmed.dropFirst().dropLast())
        }
        let lower = trimmed.lowercased()
        if let ipv6Bytes = parseIPv6Bytes(lower),
           let mappedIPv4 = extractIPv4MappedBytes(from: ipv6Bytes) {
            return formatIPv4(mappedIPv4)
        }
        return lower
    }

    public static func isTailscaleIPAddress(_ raw: String) -> Bool {
        let normalized = normalizeIPAddress(raw)
        if let ipv4 = parseIPv4UInt32(normalized) {
            return (ipv4 & 0xFFC0_0000) == 0x6440_0000
        }
        if let ipv6Bytes = parseIPv6Bytes(normalized) {
            return isTailscaleIPv6Prefix(ipv6Bytes)
        }
        return false
    }

    public static func isTailscaleIPv4Address(_ raw: String) -> Bool {
        let normalized = normalizeIPAddress(raw)
        guard let ipv4 = parseIPv4UInt32(normalized) else {
            return false
        }
        return (ipv4 & 0xFFC0_0000) == 0x6440_0000
    }

    public static func extractRemoteIPAddress(from endpoint: NWEndpoint) -> String? {
        guard case let .hostPort(host, _) = endpoint else {
            return nil
        }
        switch host {
        case let .ipv4(address):
            let bytes = Array(address.rawValue)
            guard bytes.count == 4 else {
                return nil
            }
            return formatIPv4(bytes)
        case let .ipv6(address):
            let bytes = Array(address.rawValue)
            guard bytes.count == 16 else {
                return nil
            }
            if let mapped = extractIPv4MappedBytes(from: bytes) {
                return formatIPv4(mapped)
            }
            return formatIPv6(bytes)
        case let .name(name, _):
            let normalized = normalizeIPAddress(name)
            return normalized.isEmpty ? nil : normalized
        @unknown default:
            return nil
        }
    }

    private static func parseIPv4UInt32(_ address: String) -> UInt32? {
        var addr = in_addr()
        let result = address.withCString { cString in
            inet_pton(AF_INET, cString, &addr)
        }
        guard result == 1 else {
            return nil
        }
        return UInt32(bigEndian: addr.s_addr)
    }

    private static func parseIPv6Bytes(_ address: String) -> [UInt8]? {
        var addr = in6_addr()
        let result = address.withCString { cString in
            inet_pton(AF_INET6, cString, &addr)
        }
        guard result == 1 else {
            return nil
        }
        return withUnsafeBytes(of: &addr) { Array($0) }
    }

    private static func extractIPv4MappedBytes(from ipv6Bytes: [UInt8]) -> [UInt8]? {
        guard ipv6Bytes.count == 16 else {
            return nil
        }
        for index in 0 ..< 10 where ipv6Bytes[index] != 0 {
            return nil
        }
        guard ipv6Bytes[10] == 0xFF, ipv6Bytes[11] == 0xFF else {
            return nil
        }
        return Array(ipv6Bytes[12 ..< 16])
    }

    private static func isTailscaleIPv6Prefix(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else {
            return false
        }
        return bytes[0] == 0xFD
            && bytes[1] == 0x7A
            && bytes[2] == 0x11
            && bytes[3] == 0x5C
            && bytes[4] == 0xA1
            && bytes[5] == 0xE0
    }

    private static func formatIPv4(_ bytes: [UInt8]) -> String {
        "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
    }

    private static func formatIPv6(_ bytes: [UInt8]) -> String? {
        var addr = in6_addr()
        withUnsafeMutableBytes(of: &addr) { dest in
            for index in 0 ..< min(16, bytes.count) {
                dest[index] = bytes[index]
            }
        }
        var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
        guard inet_ntop(AF_INET6, &addr, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil else {
            return nil
        }
        let utf8 = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(bytes: utf8, encoding: .utf8)?.lowercased()
    }
}

public struct TailscaleSelfStatus: Equatable, Sendable {
    public let backendState: String
    public let tailscaleIPs: [String]
    public let dnsName: String?
    public let isOnline: Bool

    public init(
        backendState: String,
        tailscaleIPs: [String],
        dnsName: String? = nil,
        isOnline: Bool
    ) {
        self.backendState = backendState
        self.tailscaleIPs = tailscaleIPs
        self.dnsName = dnsName
        self.isOnline = isOnline
    }

    public var isRunning: Bool {
        backendState == "Running"
    }

    public var preferredIPAddress: String? {
        if let ipv4 = tailscaleIPs.first(where: { TailscaleAddressClassifier.isTailscaleIPv4Address($0) }) {
            return TailscaleAddressClassifier.normalizeIPAddress(ipv4)
        }
        if let ipv6 = tailscaleIPs.first(where: { TailscaleAddressClassifier.isTailscaleIPAddress($0) }) {
            return TailscaleAddressClassifier.normalizeIPAddress(ipv6)
        }
        return nil
    }

    public func transportRoute(port: UInt16) -> TransportRoute? {
        guard isRunning, isOnline, port > 0, let address = preferredIPAddress else {
            return nil
        }
        return .tailscaleDirect(host: address, port: port)
    }
}

private struct RawTailscaleStatusResponse: Decodable {
    let backendState: String?
    let selfNode: RawTailscaleSelfNode?

    enum CodingKeys: String, CodingKey {
        case backendState = "BackendState"
        case selfNode = "Self"
    }
}

private struct RawTailscaleSelfNode: Decodable {
    let tailscaleIPs: [String]?
    let dnsName: String?
    let online: Bool?

    enum CodingKeys: String, CodingKey {
        case tailscaleIPs = "TailscaleIPs"
        case dnsName = "DNSName"
        case online = "Online"
    }
}

private struct RawTailscaleWhoisResponse: Decodable {
    let node: RawTailscaleWhoisNode?
    let userProfile: RawTailscaleWhoisUserProfile?

    enum CodingKeys: String, CodingKey {
        case node = "Node"
        case userProfile = "UserProfile"
    }
}

private struct RawTailscaleWhoisNode: Decodable {
    let id: Int64?
    let stableID: String?
    let tags: [String]?
    let online: Bool?
    let expired: Bool?

    enum CodingKeys: String, CodingKey {
        case id = "ID"
        case stableID = "StableID"
        case tags = "Tags"
        case online = "Online"
        case expired = "Expired"
    }
}

private struct RawTailscaleWhoisUserProfile: Decodable {
    let loginName: String?

    enum CodingKeys: String, CodingKey {
        case loginName = "LoginName"
    }
}

public enum TailscaleLocalAPIParser {
    public static let maxResponseBytes = 1_048_576

    public static func parseStatusResponse(_ data: Data) throws(NetworkAdapterError) -> TailscaleSelfStatus {
        guard !data.isEmpty, data.count <= maxResponseBytes else {
            throw .tailscaleLocalAPIUnavailable("LocalAPI status payload out of bounds")
        }
        let decoded: RawTailscaleStatusResponse
        do {
            decoded = try JSONDecoder().decode(RawTailscaleStatusResponse.self, from: data)
        } catch {
            throw .tailscaleLocalAPIUnavailable("failed to decode LocalAPI status JSON")
        }
        let state = decoded.backendState ?? "Unknown"
        let ips = (decoded.selfNode?.tailscaleIPs ?? [])
            .map { TailscaleAddressClassifier.normalizeIPAddress($0) }
            .filter { TailscaleAddressClassifier.isTailscaleIPAddress($0) }
        return TailscaleSelfStatus(
            backendState: state,
            tailscaleIPs: ips,
            dnsName: decoded.selfNode?.dnsName,
            isOnline: decoded.selfNode?.online ?? (state == "Running" && !ips.isEmpty)
        )
    }

    public static func parseWhoisResponse(_ data: Data) throws(NetworkAdapterError) -> TailscalePeerIdentity {
        guard !data.isEmpty, data.count <= maxResponseBytes else {
            throw .tailscalePeerDenied("LocalAPI whois payload out of bounds")
        }
        let decoded: RawTailscaleWhoisResponse
        do {
            decoded = try JSONDecoder().decode(RawTailscaleWhoisResponse.self, from: data)
        } catch {
            throw .tailscalePeerDenied("failed to decode LocalAPI whois JSON")
        }
        guard let node = decoded.node else {
            throw .tailscalePeerDenied("LocalAPI whois missing node record")
        }
        let stableID = (node.stableID?.isEmpty == false ? node.stableID : nil)
            ?? node.id.map(String.init)
            ?? ""
        guard !stableID.isEmpty else {
            throw .tailscalePeerDenied("LocalAPI whois missing node identifier")
        }
        let isExpired = node.expired ?? false
        let isOnline = !isExpired && (node.online ?? true)
        return TailscalePeerIdentity(
            nodeID: stableID,
            loginName: decoded.userProfile?.loginName ?? "",
            tags: Set(node.tags ?? []),
            isOnline: isOnline
        )
    }
}

public protocol TailnetPeerVerifier: Sendable {
    func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity
}

public protocol TailnetSelfStatusSource: Sendable {
    func fetchSelfStatus() async throws(NetworkAdapterError) -> TailscaleSelfStatus
}

public extension TailnetSelfStatusSource {
    func discoverTailscaleRoute(port: UInt16) async throws(NetworkAdapterError) -> TransportRoute? {
        let status = try await fetchSelfStatus()
        return status.transportRoute(port: port)
    }
}

public enum TailscaleLocalAPIEndpoint: Equatable, Sendable {
    case loopbackHTTP(port: UInt16, token: String)
    case unixSocket(path: String)
}

public enum TailscaleLocalAPIDiscovery {
    public static func discoverEndpoint(
        searchDirectories: [URL],
        unixSocketPaths: [String],
        fileManager: FileManager = .default
    ) -> TailscaleLocalAPIEndpoint? {
        discoverEndpoints(
            searchDirectories: searchDirectories,
            unixSocketPaths: unixSocketPaths,
            fileManager: fileManager
        ).first
    }

    public static func discoverEndpoints(
        searchDirectories: [URL],
        unixSocketPaths: [String],
        fileManager: FileManager = .default
    ) -> [TailscaleLocalAPIEndpoint] {
        var results: [TailscaleLocalAPIEndpoint] = []
        for directory in searchDirectories {
            for candidate in discoverSameUserProofs(in: directory, fileManager: fileManager)
                where !results.contains(candidate) {
                results.append(candidate)
            }
        }
        for path in unixSocketPaths where fileManager.fileExists(atPath: path) {
            let candidate = TailscaleLocalAPIEndpoint.unixSocket(path: path)
            if !results.contains(candidate) {
                results.append(candidate)
            }
        }
        return results
    }

    #if os(macOS)
        public static func defaultMacOSSearchDirectories(fileManager: FileManager = .default) -> [URL] {
            var directories: [URL] = [URL(fileURLWithPath: "/Library/Tailscale", isDirectory: true)]
            let groupContainers = fileManager.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Group Containers", isDirectory: true)
            if let entries = try? fileManager.contentsOfDirectory(
                at: groupContainers,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                let tailscaleDirs = entries
                    .filter { $0.lastPathComponent.lowercased().contains("tailscale") }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                directories.append(contentsOf: tailscaleDirs)
            }
            return directories
        }
    #endif

    public static func defaultUnixSocketPaths() -> [String] {
        [
            "/var/run/tailscaled.socket",
            "/run/tailscale/tailscaled.sock"
        ]
    }

    private static func discoverSameUserProofs(
        in directory: URL,
        fileManager: FileManager
    ) -> [TailscaleLocalAPIEndpoint] {
        var endpoints: [TailscaleLocalAPIEndpoint] = []
        let portURL = directory.appendingPathComponent("ipnport")
        if let rawPort = try? String(contentsOf: portURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           let port = UInt16(rawPort),
           port > 0 {
            let proofURL = directory.appendingPathComponent("sameuserproof-\(port)")
            if let token = try? String(contentsOf: proofURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !token.isEmpty {
                endpoints.append(.loopbackHTTP(port: port, token: token))
            }
        }
        guard let filenames = try? fileManager.contentsOfDirectory(atPath: directory.path) else {
            return endpoints
        }
        for name in filenames.sorted() where name.hasPrefix("sameuserproof-") {
            let remainder = String(name.dropFirst("sameuserproof-".count))
            let parts = remainder.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2,
               let port = UInt16(parts[0]),
               port > 0,
               !parts[1].isEmpty {
                let candidate = TailscaleLocalAPIEndpoint.loopbackHTTP(port: port, token: String(parts[1]))
                if !endpoints.contains(candidate) {
                    endpoints.append(candidate)
                }
            } else if parts.count == 1,
                      let port = UInt16(parts[0]),
                      port > 0,
                      let token = try? String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
                          .trimmingCharacters(in: .whitespacesAndNewlines),
                      !token.isEmpty {
                let candidate = TailscaleLocalAPIEndpoint.loopbackHTTP(port: port, token: token)
                if !endpoints.contains(candidate) {
                    endpoints.append(candidate)
                }
            }
        }
        return endpoints
    }
}

public struct LoopbackTailscaleLocalAPIClient: TailnetPeerVerifier, TailnetSelfStatusSource {
    public let port: UInt16
    public let token: String
    public let timeoutSeconds: TimeInterval

    public init(port: UInt16, token: String, timeoutSeconds: TimeInterval = 3.0) {
        self.port = port
        self.token = token
        self.timeoutSeconds = max(0.2, timeoutSeconds)
    }

    public func fetchSelfStatus() async throws(NetworkAdapterError) -> TailscaleSelfStatus {
        let data = try await sendGET(pathAndQuery: "/localapi/v0/status")
        return try TailscaleLocalAPIParser.parseStatusResponse(data)
    }

    public func whois(remoteAddress: String) async throws(NetworkAdapterError) -> TailscalePeerIdentity {
        let normalized = TailscaleAddressClassifier.normalizeIPAddress(remoteAddress)
        guard !normalized.isEmpty,
              let encoded = normalized.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else {
            throw .tailscalePeerDenied("invalid remote address")
        }
        let data = try await sendGET(pathAndQuery: "/localapi/v0/whois?addr=\(encoded)")
        return try TailscaleLocalAPIParser.parseWhoisResponse(data)
    }

    private func sendGET(pathAndQuery: String) async throws(NetworkAdapterError) -> Data {
        guard let url = URL(string: "http://127.0.0.1:\(port)\(pathAndQuery)") else {
            throw .tailscaleLocalAPIUnavailable("invalid LocalAPI URL")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeoutSeconds
        request.setValue("local-tailscaled.sock", forHTTPHeaderField: "Host")
        request.setValue("localapi", forHTTPHeaderField: "Sec-Tailscale")
        let basicAuth = Data(":\(token)".utf8).base64EncodedString()
        request.setValue("Basic \(basicAuth)", forHTTPHeaderField: "Authorization")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            let redacted = error.localizedDescription.replacingOccurrences(of: token, with: "[redacted]")
            throw .tailscaleLocalAPIUnavailable(redacted)
        }
        guard let http = response as? HTTPURLResponse else {
            throw .tailscaleLocalAPIUnavailable("non-HTTP LocalAPI response")
        }
        guard http.statusCode == 200 else {
            throw .tailscaleLocalAPIUnavailable("LocalAPI returned HTTP \(http.statusCode)")
        }
        guard data.count <= TailscaleLocalAPIParser.maxResponseBytes else {
            throw .tailscaleLocalAPIUnavailable("LocalAPI response exceeded size limit")
        }
        return data
    }
}
