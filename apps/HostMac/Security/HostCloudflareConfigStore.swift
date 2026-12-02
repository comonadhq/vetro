import Foundation
import NetworkAdapters
import TransportCore

struct HostCloudflareNamedConfig: Codable, Equatable, Sendable {
    var hostname: String
    var loopbackPort: UInt16
    var accessTeamDomain: String
    var accessAudience: String
    var accessAllowedEmails: [String]

    init(
        hostname: String = "",
        loopbackPort: UInt16 = HostDualWebSocketServer.defaultLoopbackPort,
        accessTeamDomain: String = "",
        accessAudience: String = "",
        accessAllowedEmails: [String] = []
    ) {
        self.hostname = hostname
        self.loopbackPort = loopbackPort
        self.accessTeamDomain = accessTeamDomain
        self.accessAudience = accessAudience
        self.accessAllowedEmails = accessAllowedEmails
    }

    var accessPolicy: CloudflareAccessPolicy? {
        let domain = accessTeamDomain.trimmingCharacters(in: .whitespacesAndNewlines)
        let audience = accessAudience.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !domain.isEmpty, !audience.isEmpty else {
            return nil
        }
        let filteredEmails = Set(accessAllowedEmails.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty })
        return CloudflareAccessPolicy(
            teamDomain: domain,
            requiredAudience: audience,
            allowedEmails: filteredEmails.isEmpty ? nil : filteredEmails
        )
    }
}

struct HostCloudflareConfigStore: Sendable {
    static let defaultService = "uk.co.comonad.vetro.host.cloudflare"
    static let configAccount = "named-tunnel-config-v1"
    static let tokenAccount = "named-tunnel-token-v1"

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

    func save(config: HostCloudflareNamedConfig, tunnelToken: String) throws(NetworkAdapterError) {
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(config)
        } catch {
            throw .peerPersistenceFailed("Failed to encode Cloudflare Named Tunnel configuration")
        }
        try backend.writeData(encoded, service: service, account: Self.configAccount)
        try backend.writeData(Data(tunnelToken.utf8), service: service, account: Self.tokenAccount)
    }

    func clear() throws(NetworkAdapterError) {
        try backend.deleteData(service: service, account: Self.configAccount)
        try backend.deleteData(service: service, account: Self.tokenAccount)
    }
}
