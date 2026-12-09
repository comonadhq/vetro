import Foundation
import NetworkAdapters
import TransportCore

enum HostCloudflareAuthKind: String, Codable, Equatable, Sendable {
    case dashboardToken
    case localCredentials
}

struct HostCloudflareNamedConfig: Codable, Equatable, Sendable {
    var hostname: String
    var loopbackPort: UInt16
    var accessTeamDomain: String
    var accessAudience: String
    var accessAllowedEmails: [String]
    var tunnelID: String?
    var tunnelName: String?
    var zoneName: String?
    var authKind: HostCloudflareAuthKind

    init(
        hostname: String = "",
        loopbackPort: UInt16 = HostDualWebSocketServer.defaultLoopbackPort,
        accessTeamDomain: String = "",
        accessAudience: String = "",
        accessAllowedEmails: [String] = [],
        tunnelID: String? = nil,
        tunnelName: String? = nil,
        zoneName: String? = nil,
        authKind: HostCloudflareAuthKind = .dashboardToken
    ) {
        self.hostname = hostname
        self.loopbackPort = loopbackPort
        self.accessTeamDomain = accessTeamDomain
        self.accessAudience = accessAudience
        self.accessAllowedEmails = accessAllowedEmails
        self.tunnelID = tunnelID
        self.tunnelName = tunnelName
        self.zoneName = zoneName
        self.authKind = authKind
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hostname = try container.decodeIfPresent(String.self, forKey: .hostname) ?? ""
        loopbackPort = try container.decodeIfPresent(UInt16.self, forKey: .loopbackPort)
            ?? HostDualWebSocketServer.defaultLoopbackPort
        accessTeamDomain = try container.decodeIfPresent(String.self, forKey: .accessTeamDomain) ?? ""
        accessAudience = try container.decodeIfPresent(String.self, forKey: .accessAudience) ?? ""
        accessAllowedEmails = try container.decodeIfPresent([String].self, forKey: .accessAllowedEmails) ?? []
        tunnelID = try container.decodeIfPresent(String.self, forKey: .tunnelID)
        tunnelName = try container.decodeIfPresent(String.self, forKey: .tunnelName)
        zoneName = try container.decodeIfPresent(String.self, forKey: .zoneName)
        authKind = try container.decodeIfPresent(HostCloudflareAuthKind.self, forKey: .authKind) ?? .dashboardToken
    }

    var accessPolicy: CloudflareAccessPolicy? {
        let domain = accessTeamDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        let audience = accessAudience.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !domain.isEmpty, !audience.isEmpty else {
            return nil
        }
        let filteredEmails = Set(
            accessAllowedEmails.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
        return CloudflareAccessPolicy(
            teamDomain: domain,
            requiredAudience: audience,
            allowedEmails: filteredEmails.isEmpty ? nil : filteredEmails
        )
    }

    var managedTunnelSummary: CloudflareManagedTunnelSummary? {
        guard authKind == .localCredentials,
              let tunnelID,
              !tunnelID.isEmpty,
              !hostname.isEmpty
        else {
            return nil
        }
        return CloudflareManagedTunnelSummary(
            tunnelID: tunnelID,
            tunnelName: tunnelName ?? "",
            hostname: hostname,
            zoneName: zoneName,
            accessConfigured: accessPolicy != nil,
            accessCapability: .unknown
        )
    }
}

private struct HostCloudflareLocalTunnelRecord: Codable, Equatable, Sendable {
    var config: HostCloudflareNamedConfig
    let credentialsJSON: String
}

struct HostCloudflareConfigStore: Sendable {
    static let defaultService = "uk.co.comonad.vetro.host.cloudflare"
    static let configAccount = "named-tunnel-config-v1"
    static let tokenAccount = "named-tunnel-token-v1"
    static let localCredentialsAccount = "named-tunnel-local-creds-v1"

    private let backend: any KeychainRecordBackend
    private let service: String

    init(
        backend: any KeychainRecordBackend = SystemKeychainRecordBackend(),
        service: String = HostCloudflareConfigStore.defaultService
    ) {
        self.backend = backend
        self.service = service
    }

    func loadConfig() throws(NetworkAdapterError) -> HostCloudflareNamedConfig? {
        if let localRecord = try loadLocalRecord() {
            return localRecord.config
        }
        guard let data = try backend.readData(service: service, account: Self.configAccount) else {
            return nil
        }
        do {
            return try JSONDecoder().decode(HostCloudflareNamedConfig.self, from: data)
        } catch {
            throw .peerPersistenceFailed("Failed to decode Cloudflare Named Tunnel configuration")
        }
    }

    func loadTunnelToken() throws(NetworkAdapterError) -> String? {
        guard let data = try backend.readData(service: service, account: Self.tokenAccount), let token = String(
            data: data,
            encoding: .utf8
        ), !token.isEmpty else {
            return nil
        }
        return token
    }

    func loadLocalCredentials() throws(NetworkAdapterError) -> CloudflareTunnelCredentials? {
        if let localRecord = try loadLocalRecord() {
            guard case let .success(credentials) = CloudflareTunnelCredentials.decode(
                from: Data(localRecord.credentialsJSON.utf8)
            ) else {
                throw .peerPersistenceFailed("Failed to decode Cloudflare Tunnel credentials")
            }
            return credentials
        }
        guard let data = try backend.readData(service: service, account: Self.localCredentialsAccount) else {
            return nil
        }
        guard case let .success(credentials) = CloudflareTunnelCredentials.decode(from: data) else {
            throw .peerPersistenceFailed("Failed to decode Cloudflare Tunnel credentials")
        }
        return credentials
    }

    func save(config: HostCloudflareNamedConfig, tunnelToken: String) throws(NetworkAdapterError) {
        var dashboardConfig = config
        dashboardConfig.authKind = .dashboardToken
        try writeConfigRecord(dashboardConfig)
        try backend.writeData(Data(tunnelToken.utf8), service: service, account: Self.tokenAccount)
        try backend.deleteData(service: service, account: Self.localCredentialsAccount)
    }

    func save(
        config: HostCloudflareNamedConfig,
        localCredentials: CloudflareTunnelCredentials
    ) throws(NetworkAdapterError) {
        var localConfig = config
        localConfig.authKind = .localCredentials
        let credsJSON: String
        do {
            credsJSON = try localCredentials.encodedJSONString()
        } catch {
            throw .peerPersistenceFailed("Failed to encode Cloudflare Tunnel credentials")
        }
        let record = HostCloudflareLocalTunnelRecord(config: localConfig, credentialsJSON: credsJSON)
        try writeLocalRecord(record)
        try? backend.deleteData(service: service, account: Self.configAccount)
        try? backend.deleteData(service: service, account: Self.tokenAccount)
    }

    func saveConfigOnly(_ config: HostCloudflareNamedConfig) throws(NetworkAdapterError) {
        if config.authKind == .localCredentials, var record = try loadLocalRecord() {
            record.config = config
            try writeLocalRecord(record)
            return
        }
        try writeConfigRecord(config)
    }

    func clear() throws(NetworkAdapterError) {
        try backend.deleteData(service: service, account: Self.localCredentialsAccount)
        try backend.deleteData(service: service, account: Self.configAccount)
        try backend.deleteData(service: service, account: Self.tokenAccount)
    }

    private func loadLocalRecord() throws(NetworkAdapterError) -> HostCloudflareLocalTunnelRecord? {
        guard let data = try backend.readData(service: service, account: Self.localCredentialsAccount) else {
            return nil
        }
        return try? JSONDecoder().decode(HostCloudflareLocalTunnelRecord.self, from: data)
    }

    private func writeLocalRecord(_ record: HostCloudflareLocalTunnelRecord) throws(NetworkAdapterError) {
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(record)
        } catch {
            throw .peerPersistenceFailed("Failed to encode Cloudflare local tunnel record")
        }
        try backend.writeData(encoded, service: service, account: Self.localCredentialsAccount)
    }

    private func writeConfigRecord(_ config: HostCloudflareNamedConfig) throws(NetworkAdapterError) {
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(config)
        } catch {
            throw .peerPersistenceFailed("Failed to encode Cloudflare Named Tunnel configuration")
        }
        try backend.writeData(encoded, service: service, account: Self.configAccount)
    }
}
