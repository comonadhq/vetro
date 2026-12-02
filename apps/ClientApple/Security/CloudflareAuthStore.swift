import Foundation
import NetworkAdapters

enum StoredCloudflareCredential: Codable, Equatable, Sendable {
    case serviceToken(clientID: String, clientSecret: String)
    case accessJWT(String)

    var tunnelAuth: CloudflareTunnelAuth {
        switch self {
        case let .serviceToken(clientID, clientSecret):
            .serviceToken(clientID: clientID, clientSecret: clientSecret)
        case let .accessJWT(jwt):
            .accessJWT(jwt)
        }
    }
}

actor CloudflareAuthStore {
    static let defaultService = "uk.co.comonad.vetro.client.cloudflare.auth"
    static let defaultAccount = "hostname-credentials-v1"

    private let backend: any ClientKeychainBackend
    private let service: String
    private let account: String

    init(
        backend: any ClientKeychainBackend = SystemClientKeychainBackend(),
        service: String = CloudflareAuthStore.defaultService,
        account: String = CloudflareAuthStore.defaultAccount
    ) {
        self.backend = backend
        self.service = service
        self.account = account
    }

    func auth(forHostname hostname: String) -> CloudflareTunnelAuth {
        let key = Self.normalizeHostname(hostname)
        guard !key.isEmpty,
              let map = try? loadMap(),
              let stored = map[key]
        else {
            return .none
        }
        return stored.tunnelAuth
    }

    func storedCredential(forHostname hostname: String) -> StoredCloudflareCredential? {
        let key = Self.normalizeHostname(hostname)
        guard !key.isEmpty, let map = try? loadMap() else {
            return nil
        }
        return map[key]
    }

    func saveServiceToken(
        clientID: String,
        clientSecret: String,
        forHostname hostname: String
    ) throws(ClientKeychainError) {
        let key = Self.normalizeHostname(hostname)
        let trimmedID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !trimmedID.isEmpty, !trimmedSecret.isEmpty else {
            throw .writeFailed("Hostname, client ID, and client secret are required.")
        }
        var map = try loadMap()
        map[key] = .serviceToken(clientID: trimmedID, clientSecret: trimmedSecret)
        try persist(map)
    }

    func saveAccessJWT(_ jwt: String, forHostname hostname: String) throws(ClientKeychainError) {
        let key = Self.normalizeHostname(hostname)
        let trimmed = jwt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !trimmed.isEmpty else {
            throw .writeFailed("Hostname and Cloudflare Access JWT are required.")
        }
        var map = try loadMap()
        map[key] = .accessJWT(trimmed)
        try persist(map)
    }

    func clearAuth(forHostname hostname: String) throws(ClientKeychainError) {
        let key = Self.normalizeHostname(hostname)
        guard !key.isEmpty else {
            return
        }
        var map = try loadMap()
        guard map.removeValue(forKey: key) != nil else {
            return
        }
        if map.isEmpty {
            try backend.deleteData(service: service, account: account)
        } else {
            try persist(map)
        }
    }

    private func loadMap() throws(ClientKeychainError) -> [String: StoredCloudflareCredential] {
        guard let raw = try backend.readData(service: service, account: account) else {
            return [:]
        }
        do {
            return try JSONDecoder().decode([String: StoredCloudflareCredential].self, from: raw)
        } catch {
            throw .decodingFailed("Failed to decode saved Cloudflare Access credentials")
        }
    }

    private func persist(_ map: [String: StoredCloudflareCredential]) throws(ClientKeychainError) {
        let data: Data
        do {
            data = try JSONEncoder().encode(map)
        } catch {
            throw .writeFailed("Failed to encode Cloudflare Access credentials")
        }
        try backend.writeData(data, service: service, account: account)
    }

    static func normalizeHostname(_ hostname: String) -> String {
        hostname.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
