import CryptoNoise
import Foundation
import NetworkAdapters
import Security
import TransportCore

struct ManualPairingInput: Equatable, Sendable {
    var hostAddress: String
    var portString: String
    var hostPublicKeyBase64URL: String
    var preSharedKeyBase64URL: String
    var hostName: String

    init(
        hostAddress: String = "",
        portString: String = "",
        hostPublicKeyBase64URL: String = "",
        preSharedKeyBase64URL: String = "",
        hostName: String = ""
    ) {
        self.hostAddress = hostAddress
        self.portString = portString
        self.hostPublicKeyBase64URL = hostPublicKeyBase64URL
        self.preSharedKeyBase64URL = preSharedKeyBase64URL
        self.hostName = hostName
    }
}

enum ClientKeychainError: Error, Equatable, Sendable {
    case readFailed(String)
    case writeFailed(String)
    case deleteFailed(String)
    case decodingFailed(String)
}

protocol ClientKeychainBackend: Sendable {
    func readData(service: String, account: String) throws(ClientKeychainError) -> Data?
    func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError)
    func deleteData(service: String, account: String) throws(ClientKeychainError)
}

struct SystemClientKeychainBackend: ClientKeychainBackend {
    static var accessibilityAttributeName: String {
        kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
    }

    func readData(service: String, account: String) throws(ClientKeychainError) -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw .readFailed("Keychain read failed with status \(status)")
        }
        return data
    }

    func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError) {
        let query = baseQuery(service: service, account: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: Self.accessibilityAttributeName
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw .writeFailed("Keychain update failed with status \(updateStatus)")
        }
        var addQuery = query
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = Self.accessibilityAttributeName
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw .writeFailed("Keychain add failed with status \(addStatus)")
        }
    }

    func deleteData(service: String, account: String) throws(ClientKeychainError) {
        let query = baseQuery(service: service, account: account)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw .deleteFailed("Keychain delete failed with status \(status)")
        }
    }

    private func baseQuery(service: String, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }
}

final class InMemoryClientKeychainBackend: ClientKeychainBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: Data] = [:]

    func readData(service: String, account: String) throws(ClientKeychainError) -> Data? {
        lock.withLock { entries["\(service)::\(account)"] }
    }

    func writeData(_ data: Data, service: String, account: String) throws(ClientKeychainError) {
        lock.withLock { entries["\(service)::\(account)"] = data }
    }

    func deleteData(service: String, account: String) throws(ClientKeychainError) {
        lock.withLock { _ = entries.removeValue(forKey: "\(service)::\(account)") }
    }
}

struct ClientIdentityLoadResult: Sendable {
    let key: NoisePrivateKey
    let didCreateNewKey: Bool
}

struct ClientIdentityStore: Sendable {
    static let defaultService = "uk.co.comonad.vetro.client.identity"
    static let defaultAccount = "static-x25519-v1"

    private let backend: any ClientKeychainBackend
    private let service: String
    private let account: String

    init(
        backend: any ClientKeychainBackend = SystemClientKeychainBackend(),
        service: String = ClientIdentityStore.defaultService,
        account: String = ClientIdentityStore.defaultAccount
    ) {
        self.backend = backend
        self.service = service
        self.account = account
    }

    func loadExistingStaticKey() throws(ClientKeychainError) -> NoisePrivateKey? {
        guard let rawBytes = try backend.readData(service: service, account: account) else {
            return nil
        }
        do {
            return try NoisePrivateKey(rawBytes: rawBytes)
        } catch {
            throw .decodingFailed("Failed to decode persisted client static key")
        }
    }

    func loadOrCreateStaticKey() throws(ClientKeychainError) -> ClientIdentityLoadResult {
        if let rawBytes = try backend.readData(service: service, account: account) {
            do {
                let existing = try NoisePrivateKey(rawBytes: rawBytes)
                return ClientIdentityLoadResult(key: existing, didCreateNewKey: false)
            } catch {
                throw .decodingFailed("Failed to decode persisted client static key")
            }
        }
        let freshKey = NoisePrivateKey()
        try backend.writeData(freshKey.rawRepresentation, service: service, account: account)
        return ClientIdentityLoadResult(key: freshKey, didCreateNewKey: true)
    }

    func deleteStaticKey() throws(ClientKeychainError) {
        try backend.deleteData(service: service, account: account)
    }
}

struct PairedHostRecord: Equatable, Identifiable, Sendable {
    var id: String {
        publicKeyHex
    }

    let hostName: String
    let publicKeyHex: String
    let endpoints: [String]
    let pairedAtUnixSeconds: Int64
    private(set) var lastConnectedAtUnixSeconds: Int64?
    private(set) var groupID: String?
    let stableNodeID: String?
    let signerLoginName: String?
    var wakeMACAddresses: [String]

    init(
        hostName: String,
        publicKeyHex: String,
        endpoints: [String],
        pairedAtUnixSeconds: Int64,
        lastConnectedAtUnixSeconds: Int64?,
        groupID: String? = nil,
        stableNodeID: String? = nil,
        signerLoginName: String? = nil,
        wakeMACAddresses: [String] = []
    ) {
        self.hostName = hostName
        self.publicKeyHex = publicKeyHex
        self.endpoints = endpoints
        self.pairedAtUnixSeconds = pairedAtUnixSeconds
        self.lastConnectedAtUnixSeconds = lastConnectedAtUnixSeconds
        self.groupID = groupID
        self.stableNodeID = stableNodeID
        self.signerLoginName = signerLoginName
        self.wakeMACAddresses = Self.normalizeWakeMACStrings(wakeMACAddresses)
    }

    func noisePublicKey() throws(NoiseError) -> NoisePublicKey {
        try NoisePublicKey(rawBytes: NoiseEncoding.decodeHex(publicKeyHex))
    }

    func updatingLastConnected(_ unixSeconds: Int64) -> Self {
        var updated = self
        updated.lastConnectedAtUnixSeconds = unixSeconds
        return updated
    }

    func updatingGroupID(_ nextGroupID: String?) -> Self {
        var updated = self
        updated.groupID = nextGroupID
        return updated
    }

    var parsedRoutes: [TransportRoute] {
        var unique: [TransportRoute] = []
        for raw in endpoints {
            guard let route = try? QRScannerAdapter.parseTransportRoute(raw) else {
                continue
            }
            if !unique.contains(route) {
                unique.append(route)
            }
        }
        return unique.sorted { lhs, rhs in
            if lhs.priorityRank != rhs.priorityRank {
                return lhs.priorityRank < rhs.priorityRank
            }
            return lhs.canonicalString < rhs.canonicalString
        }
    }

    var tailscaleRoute: TransportRoute? {
        parsedRoutes.first { route in
            if case .tailnet = route {
                return true
            }
            return false
        }
    }

    var localNetworkRoute: TransportRoute? {
        parsedRoutes.first { $0.isLocalNetwork }
    }

    var cloudflareNamedRoute: TransportRoute? {
        parsedRoutes.first { route in
            if case .cloudflareNamedTunnel = route {
                return true
            }
            return false
        }
    }

    var cloudflareQuickRoute: TransportRoute? {
        parsedRoutes.first { route in
            if case .cloudflareQuickTunnel = route {
                return true
            }
            return false
        }
    }

    var cloudflareNamedHostname: String? {
        if case let .cloudflareNamedTunnel(hostname) = cloudflareNamedRoute {
            return hostname
        }
        return nil
    }
}

actor PairedHostStore {
    static let defaultService = "uk.co.comonad.vetro.client.hosts"
    static let defaultAccount = "paired-hosts-v1"

    private let backend: any ClientKeychainBackend
    private let service: String
    private let account: String

    init(
        backend: any ClientKeychainBackend = SystemClientKeychainBackend(),
        service: String = PairedHostStore.defaultService,
        account: String = PairedHostStore.defaultAccount
    ) {
        self.backend = backend
        self.service = service
        self.account = account
    }

    func loadHosts() throws(ClientKeychainError) -> [PairedHostRecord] {
        guard let rawData = try backend.readData(service: service, account: account) else {
            return []
        }
        do {
            return try JSONDecoder().decode([PairedHostRecord].self, from: rawData)
        } catch {
            throw .decodingFailed("Failed to decode paired hosts")
        }
    }

    @discardableResult
    func saveHost(_ record: PairedHostRecord) throws(ClientKeychainError) -> PairedHostRecord {
        var hosts = try loadHosts()
        let saved = hosts.first { $0.publicKeyHex == record.publicKeyHex }.map { firstPairing in
            let mergedMACs = record.wakeMACAddresses.isEmpty ? firstPairing.wakeMACAddresses : record.wakeMACAddresses
            return PairedHostRecord(
                hostName: record.hostName,
                publicKeyHex: record.publicKeyHex,
                endpoints: record.endpoints,
                pairedAtUnixSeconds: firstPairing.pairedAtUnixSeconds,
                lastConnectedAtUnixSeconds: record.lastConnectedAtUnixSeconds,
                groupID: record.groupID ?? firstPairing.groupID,
                stableNodeID: record.stableNodeID,
                signerLoginName: record.signerLoginName,
                wakeMACAddresses: mergedMACs
            )
        } ?? record
        hosts.removeAll { $0.publicKeyHex == record.publicKeyHex }
        hosts.append(saved)
        hosts.sort { $0.hostName.localizedCaseInsensitiveCompare($1.hostName) == .orderedAscending }
        try persist(hosts)
        return saved
    }

    @discardableResult
    func updateLastConnected(publicKeyHex: String, unixSeconds: Int64) throws(ClientKeychainError) -> Bool {
        var hosts = try loadHosts()
        guard let index = hosts.firstIndex(where: { $0.publicKeyHex == publicKeyHex }) else {
            return false
        }
        hosts[index] = hosts[index].updatingLastConnected(unixSeconds)
        try persist(hosts)
        return true
    }

    func updateGroupID(publicKeyHex: String, groupID: String?) throws(ClientKeychainError) {
        var hosts = try loadHosts()
        guard let index = hosts.firstIndex(where: { $0.publicKeyHex == publicKeyHex }) else {
            return
        }
        hosts[index] = hosts[index].updatingGroupID(groupID)
        try persist(hosts)
    }

    func clearGroupID(_ groupID: String) throws(ClientKeychainError) {
        var hosts = try loadHosts()
        var didChange = false
        for index in hosts.indices where hosts[index].groupID == groupID {
            hosts[index] = hosts[index].updatingGroupID(nil)
            didChange = true
        }
        if didChange {
            try persist(hosts)
        }
    }

    func removeHost(publicKeyHex: String) throws(ClientKeychainError) {
        var hosts = try loadHosts()
        let beforeCount = hosts.count
        hosts.removeAll { $0.publicKeyHex == publicKeyHex }
        guard hosts.count != beforeCount else {
            return
        }
        if hosts.isEmpty {
            try backend.deleteData(service: service, account: account)
        } else {
            try persist(hosts)
        }
    }

    func persist(_ hosts: [PairedHostRecord]) throws(ClientKeychainError) {
        let encoded: Data
        do {
            encoded = try JSONEncoder().encode(hosts)
        } catch {
            throw .writeFailed("Failed to encode paired hosts")
        }
        try backend.writeData(encoded, service: service, account: account)
    }
}

extension TransportRoute {
    var isLocalNetwork: Bool {
        if case .localNetwork = self {
            return true
        }
        return false
    }

    func quicDialEndpoint(tailnet: TailnetDialEndpointResolver) async -> QuicDialEndpoint? {
        switch self {
        case let .localNetwork(host, port):
            QuicDialEndpoint(host: host, port: port)
        case let .tailnet(route):
            await tailnet(route)
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            nil
        }
    }

    var isCloudflareTunnel: Bool {
        switch self {
        case .cloudflareNamedTunnel, .cloudflareQuickTunnel:
            true
        case .localNetwork, .tailnet:
            false
        }
    }

    var cloudflareHostname: String? {
        switch self {
        case let .cloudflareNamedTunnel(hostname), let .cloudflareQuickTunnel(hostname):
            hostname
        case .localNetwork, .tailnet:
            nil
        }
    }
}

typealias DualWSSEndpointResolver = @Sendable (
    TransportRoute,
    CloudflareTunnelAuth
) throws(NetworkAdapterError) -> DualWebSocketEndpoint

struct ParsedManualPairing: Equatable, Sendable {
    let host: String
    let port: UInt16
    let route: TransportRoute
    let hostPublicKey: NoisePublicKey
    let preSharedKey: NoisePreSharedKey
    let hostName: String

    var formattedEndpoint: String {
        route.canonicalString
    }
}

enum PairingRequest: Equatable, Sendable {
    case qr(PairingPayload)
    case manual(ParsedManualPairing)
}

struct PairingExecutionContext: Sendable {
    let hostStore: PairedHostStore
    let identityStore: ClientIdentityStore
    let clientName: String
    let nowUnixSeconds: Int64
    let hostAllowance: @Sendable (NoisePublicKey) async -> HostAllowance
    let hostAddressResolver: ConnectionCheckEngine.HostAddressResolver
    let tailnetDialEndpoint: TailnetDialEndpointResolver
    let transportFactory: QRScannerAdapter.TransportFactory
    let cloudflareAuthProvider: ConnectionCheckEngine.CloudflareAuthProvider
    let dualWSSEndpointResolver: DualWSSEndpointResolver

    init(
        hostStore: PairedHostStore,
        identityStore: ClientIdentityStore,
        clientName: String,
        nowUnixSeconds: Int64,
        hostAllowance: @escaping @Sendable (NoisePublicKey) async -> HostAllowance,
        hostAddressResolver: @escaping ConnectionCheckEngine.HostAddressResolver = {
            await TailscaleAddressClassifier.resolveIPAddresses(forHost: $0)
        },
        tailnetDialEndpoint: @escaping TailnetDialEndpointResolver = { _ in nil },
        transportFactory: @escaping QRScannerAdapter.TransportFactory = {
            LiveClientTransportSession(clientStaticKey: $0)
        },
        cloudflareAuthProvider: @escaping ConnectionCheckEngine.CloudflareAuthProvider = { _ in .none },
        dualWSSEndpointResolver: @escaping DualWSSEndpointResolver = { route, auth throws(NetworkAdapterError) in
            try DualWebSocketEndpoint(route: route, auth: auth)
        }
    ) {
        self.hostStore = hostStore
        self.identityStore = identityStore
        self.clientName = clientName
        self.nowUnixSeconds = nowUnixSeconds
        self.hostAllowance = hostAllowance
        self.hostAddressResolver = hostAddressResolver
        self.tailnetDialEndpoint = tailnetDialEndpoint
        self.transportFactory = transportFactory
        self.cloudflareAuthProvider = cloudflareAuthProvider
        self.dualWSSEndpointResolver = dualWSSEndpointResolver
    }

    func access(_ route: TransportRoute, toHost hostKey: NoisePublicKey) async -> RouteAccess {
        await routeAccess(route, for: hostAllowance(hostKey))
    }
}
