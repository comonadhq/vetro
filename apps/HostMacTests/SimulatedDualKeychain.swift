import CryptoNoise
import Foundation
import NetworkAdapters
import Security
import Synchronization
import Testing
@testable import VetroHost

struct HostKeychainRecord: Hashable, Sendable, CustomTestStringConvertible {
    static let identity = Self(HostIdentityStore.defaultService, HostIdentityStore.defaultAccount)
    static let peers = Self(KeychainPeerStore.defaultService, KeychainPeerStore.defaultAccount)
    static let revokeMarks = Self(HostRevokeMarks.defaultService, HostRevokeMarks.defaultAccount)
    static let tailnetKey = Self(HostTailnetStateKeyStore.defaultService, HostTailnetStateKeyStore.defaultAccount)
    static let unlockPassword = Self(HostUnlockPasswordStore.defaultService, HostUnlockPasswordStore.defaultAccount)
    static let all = [
        identity,
        peers,
        revokeMarks,
        tailnetKey,
        unlockPassword,
        Self(HostCloudflareConfigStore.defaultService, HostCloudflareConfigStore.configAccount),
        Self(HostCloudflareConfigStore.defaultService, HostCloudflareConfigStore.tokenAccount),
        Self(HostCloudflareConfigStore.defaultService, HostCloudflareConfigStore.localCredentialsAccount)
    ]

    let service: String
    let account: String

    init(_ service: String, _ account: String) {
        self.service = service
        self.account = account
    }

    var testDescription: String {
        "\(service) \(account)"
    }
}

final class SimulatedDualKeychain: Sendable {
    static let markerByte = Data([0xFF])

    enum Partition: CaseIterable {
        case login
        case dataProtection
    }

    private struct Item {
        var data: Data
        var label: Data?
    }

    private struct State {
        var items: [Partition: [HostKeychainRecord: Item]] = [.login: [:], .dataProtection: [:]]
        var deleteStatus: [Partition: OSStatus] = [:]
        var lookupStatus: [Partition: OSStatus] = [:]
        var queriesWithNoChoice = 0
        var secretReads = 0
    }

    private let hasEntitlement: Bool
    private let state = Mutex(State())

    init(hasEntitlement: Bool = true) {
        self.hasEntitlement = hasEntitlement
    }

    var queriesWithNoChoice: Int {
        state.withLock(\.queriesWithNoChoice)
    }

    var secretReads: Int {
        state.withLock(\.secretReads)
    }

    func put(_ data: Data, for record: HostKeychainRecord, in partition: Partition) {
        state.withLock { $0.items[partition]?[record] = Item(data: data) }
    }

    func putMarker(for record: HostKeychainRecord) {
        let marker = Item(
            data: Self.markerByte,
            label: SystemKeychainRecordBackend.movedRecordLabel
        )
        state.withLock { $0.items[.login]?[record] = marker }
    }

    func hideLogin() -> @Sendable () -> Void {
        let hidden = state.withLock { state in
            defer { state.items[.login] = [:] }
            return state.items[.login]
        }
        return { [self] in state.withLock { $0.items[.login] = hidden } }
    }

    func resetLogin() {
        state.withLock { $0.items[.login] = [:] }
    }

    func data(for record: HostKeychainRecord, in partition: Partition) -> Data? {
        state.withLock { $0.items[partition]?[record]?.data }
    }

    func partitions(holding record: HostKeychainRecord) -> [Partition] {
        Partition.allCases.filter { data(for: record, in: $0) != nil }
    }

    func setDeleteStatus(_ status: OSStatus?, in partition: Partition) {
        state.withLock { $0.deleteStatus[partition] = status }
    }

    func setLookupStatus(_ status: OSStatus, in partition: Partition) {
        state.withLock { $0.lookupStatus[partition] = status }
    }

    func makeBackend() -> SystemKeychainRecordBackend {
        SystemKeychainRecordBackend(environment: [:], processEnvironment: [:], operations: operations)
    }

    private var operations: SecurityKeychainOperations {
        SecurityKeychainOperations(
            copyMatching: { self.copyMatching($0 as NSDictionary, $1) },
            update: { self.update($0 as NSDictionary, $1 as NSDictionary) },
            add: { attributes, _ in self.add(attributes as NSDictionary) },
            delete: { self.delete($0 as NSDictionary) }
        )
    }

    private func copyMatching(_ query: NSDictionary, _ result: UnsafeMutablePointer<CFTypeRef?>?) -> OSStatus {
        withPartitions(of: query) { state, record, partitions in
            if let partition = partitions.first, let status = state.lookupStatus[partition] {
                return status
            }
            guard partitions != [.dataProtection] || hasEntitlement else {
                return SecurityKeychainOperations.statusItemNotFound
            }
            let found = partitions.compactMap { state.items[$0]?[record] }.first
            guard let found else {
                return SecurityKeychainOperations.statusItemNotFound
            }
            let answer = NSMutableDictionary()
            answer[kSecAttrGeneric as String] = found.label
            if query[kSecReturnData as String] as? Bool == true {
                state.secretReads += 1
                answer[kSecValueData as String] = NSMutableData(data: found.data)
            }
            result?.pointee = answer
            return errSecSuccess
        }
    }

    private func update(_ query: NSDictionary, _ attributes: NSDictionary) -> OSStatus {
        write(query, attributes) { $0 != nil ? errSecSuccess : SecurityKeychainOperations.statusItemNotFound }
    }

    private func add(_ attributes: NSDictionary) -> OSStatus {
        write(attributes, attributes) { $0 == nil ? errSecSuccess : errSecDuplicateItem }
    }

    private func write(
        _ query: NSDictionary,
        _ attributes: NSDictionary,
        statusForExisting: (Data?) -> OSStatus
    ) -> OSStatus {
        withPartitions(of: query) { state, record, partitions in
            guard let partition = partitions.first, let data = attributes[kSecValueData as String] as? Data else {
                return errSecParam
            }
            guard partition == .login || hasEntitlement else {
                return errSecMissingEntitlement
            }
            let existing = state.items[partition]?[record]
            let status = statusForExisting(existing?.data)
            if status == errSecSuccess {
                state.items[partition]?[record] = Item(data: data, label: existing?.label)
            }
            return status
        }
    }

    private func delete(_ query: NSDictionary) -> OSStatus {
        withPartitions(of: query) { state, record, partitions in
            var status = SecurityKeychainOperations.statusItemNotFound
            for partition in partitions {
                if partition == .dataProtection, !hasEntitlement {
                    return errSecMissingEntitlement
                }
                if let failure = state.deleteStatus[partition] {
                    return failure
                }
                if state.items[partition]?.removeValue(forKey: record) != nil {
                    status = errSecSuccess
                }
            }
            return status
        }
    }

    private func withPartitions(
        of query: NSDictionary,
        _ body: (inout State, HostKeychainRecord, [Partition]) -> OSStatus
    ) -> OSStatus {
        guard let service = query[kSecAttrService as String] as? String,
              let account = query[kSecAttrAccount as String] as? String
        else {
            return errSecParam
        }
        let choice = query[kSecUseDataProtectionKeychain as String] as? Bool
        return state.withLock { state in
            if choice == nil {
                state.queriesWithNoChoice += 1
            }
            let partitions: [Partition] = switch choice {
            case true?: [.dataProtection]
            case false?: [.login]
            case nil: hasEntitlement ? [.dataProtection, .login] : [.login]
            }
            return body(&state, HostKeychainRecord(service, account), partitions)
        }
    }
}

func makePairedPhone() -> PairedPeer {
    PairedPeer(
        id: "phone",
        name: "Alex iPhone",
        publicKey: NoisePrivateKey().publicKey,
        pairedAtUnixSeconds: 1000
    )
}

@MainActor
extension SimulatedDualKeychain {
    func makeController(
        wish: SharingWish,
        mark: HostKeyMark = .inMemory()
    ) throws -> HostSessionController {
        let backend = makeBackend()
        return try HostSessionController(
            identityStore: HostIdentityStore(backend: backend, mark: mark),
            enableBonjour: false,
            peerStore: KeychainPeerStore(backend: backend),
            revokeMarkStore: HostRevokeMarks(backend: backend),
            accessibilityChecker: StubAccessibilityChecker(trusted: true),
            screenRecordingChecker: StubScreenRecordingChecker(granted: true),
            tailnetSettings: makeIsolatedHostTailnetSettings(),
            sharingSettings: .inMemory(wish: wish),
            cloudflareConfigStore: HostCloudflareConfigStore(backend: backend)
        )
    }
}
